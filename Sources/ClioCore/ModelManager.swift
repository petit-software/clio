import Foundation
import Observation

/// Progress for one in-flight download.
public struct DownloadProgress: Sendable, Equatable {
    public var receivedBytes: Int64
    public var totalBytes: Int64
    public var completedFiles: Int
    public var totalFiles: Int

    public init(receivedBytes: Int64, totalBytes: Int64,
                completedFiles: Int, totalFiles: Int) {
        self.receivedBytes = receivedBytes
        self.totalBytes = totalBytes
        self.completedFiles = completedFiles
        self.totalFiles = totalFiles
    }

    public var fraction: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1, Double(receivedBytes) / Double(totalBytes))
    }
}

/// The model catalog, what's installed, and moving between the two (§5.5).
///
/// Installed models are discovered from disk rather than tracked in settings:
/// the folder either exists and is complete or it doesn't, and that survives a
/// settings reset, a manual drop-in, and a model another tool downloaded.
@MainActor
@Observable
public final class ModelManager {

    public private(set) var catalog: [CatalogModel] = []
    public private(set) var installed: [InstalledModel] = []
    public private(set) var downloads: [String: DownloadProgress] = [:]
    public private(set) var failures: [String: String] = [:]

    /// Fires when the installed set changes — a download finished, a model was
    /// deleted, one was found in the shared cache. The app uses it to keep its
    /// selected model pointing at something that exists.
    public var onInstalledChanged: (() -> Void)?

    private let transport: any ModelTransport
    private let modelsDirectory: URL
    private let huggingFaceCache: URL
    private var tasks: [String: Task<Void, Never>] = [:]

    /// Free bytes on the volume holding a folder; nil when the volume will
    /// not say. A property so a test can stand in a full disk.
    var freeBytes: (URL) -> Int64? = ModelManager.freeBytes(at:)

    public init(transport: any ModelTransport = HuggingFaceTransport(),
                modelsDirectory: URL = AppPaths.modelsDirectory,
                huggingFaceCache: URL = AppPaths.huggingFaceCache) {
        self.transport = transport
        self.modelsDirectory = modelsDirectory
        self.huggingFaceCache = huggingFaceCache
        self.catalog = ModelCatalog.load()
        refreshInstalled()
    }

    /// For previews and tests: a manager with fixed state that does no disk
    /// scan. The real initialiser discovers what is installed by reading the
    /// models directory, which in a preview would show whatever this machine
    /// happens to have downloaded.
    public static func simulating(
        catalog: [CatalogModel] = ModelCatalog.builtIn,
        installed: [InstalledModel] = [],
        downloads: [String: DownloadProgress] = [:],
        failures: [String: String] = [:]
    ) -> ModelManager {
        let manager = ModelManager(
            transport: HuggingFaceTransport(),
            modelsDirectory: URL(fileURLWithPath: "/nonexistent-preview"),
            huggingFaceCache: URL(fileURLWithPath: "/nonexistent-preview"))
        manager.catalog = catalog
        manager.installed = installed
        manager.downloads = downloads
        manager.failures = failures
        return manager
    }

    // MARK: Discovery

    /// Rescans both our own models directory and the shared Hugging Face
    /// cache, so a model another tool already downloaded is not downloaded
    /// again.
    public func refreshInstalled() {
        var found: [String: InstalledModel] = [:]

        for url in Self.modelDirectories(in: modelsDirectory) {
            let id = url.lastPathComponent
            found[id] = InstalledModel(id: id,
                                       displayName: displayName(for: id),
                                       sizeBytes: Self.directorySize(of: url),
                                       url: url,
                                       kind: Self.kind(of: url),
                                       isLinked: Self.isLinked(url))
        }

        // Ours wins on a tie: we can delete our own copy, never the shared one.
        for url in Self.huggingFaceModelDirectories(cache: huggingFaceCache) {
            let id = url.lastPathComponent
            guard found[id] == nil else { continue }
            found[id] = InstalledModel(id: id,
                                       displayName: displayName(for: id),
                                       sizeBytes: Self.directorySize(of: url),
                                       url: url)
        }

        let sorted = found.values.sorted { $0.displayName < $1.displayName }
        guard sorted != installed else { return }
        installed = sorted
        onInstalledChanged?()
    }

    public func isInstalled(_ id: String) -> Bool {
        installed.contains { $0.id == id }
    }

    public func installedModel(id: String?) -> InstalledModel? {
        guard let id else { return nil }
        return installed.first { $0.id == id }
    }

    /// The installed models of one kind, in display order.
    public func installed(_ kind: ModelKind) -> [InstalledModel] {
        installed.filter { $0.kind == kind }
    }

    /// The rows Settings shows: everything on offer, plus a retired model
    /// only while a copy of it is installed — see `CatalogModel.retired`.
    public var listedCatalog: [CatalogModel] {
        catalog.filter { !$0.retired || isInstalled($0.id) }
    }

    /// The rows for one section of the Model tab: transcription models, or
    /// summarization models.
    public func listedCatalog(_ kind: ModelKind) -> [CatalogModel] {
        listedCatalog.filter { $0.kind == kind }
    }

    /// Installed models of one kind that the catalog does not list: ones
    /// the user linked from elsewhere, and ones found in the shared cache.
    public func otherInstalled(_ kind: ModelKind) -> [InstalledModel] {
        let listed = Set(listedCatalog.map(\.id))
        return installed(kind).filter { !listed.contains($0.id) }
    }

    /// A model folder is one containing at least one compiled Core ML model,
    /// or one GGUF. That is also what makes a half-finished download not
    /// count as installed: a WhisperKit download has loose files before its
    /// first `.mlmodelc`, and a GGUF is written as `.partial` until whole.
    static func modelDirectories(in root: URL) -> [URL] {
        let manager = FileManager.default
        guard let entries = try? manager.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.isDirectoryKey])
        else { return [] }

        return entries.filter { url in
            var isDirectory: ObjCBool = false
            guard manager.fileExists(atPath: url.path, isDirectory: &isDirectory),
                  isDirectory.boolValue else { return false }
            let contents = (try? manager.contentsOfDirectory(atPath: url.path)) ?? []
            return contents.contains { $0.hasSuffix(".mlmodelc") || $0.lowercased().hasSuffix(".gguf") }
                || SpeakerModels.isInstalled(at: url)
        }
    }

    /// Whether the folder, or the GGUF in it, is a symbolic link — a model
    /// the user added from elsewhere on disk.
    static func isLinked(_ url: URL) -> Bool {
        func isLink(_ url: URL) -> Bool {
            (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true
        }
        if isLink(url) { return true }
        let contents = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
        return contents.contains { $0.lowercased().hasSuffix(".gguf") && isLink(url.appendingPathComponent($0)) }
    }

    /// Speech, language or speaker, from what is in the folder. The
    /// speaker models are compiled Core ML too, but never at the top of
    /// their folder: each sits three folders down, under its own name.
    static func kind(of url: URL) -> ModelKind {
        if SpeakerModels.isSpeakerFolder(url) { return .speaker }
        let contents = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
        return contents.contains { $0.hasSuffix(".mlmodelc") } ? .speech : .language
    }

    /// `~/.cache/huggingface/hub/models--<org>--<repo>/snapshots/<rev>/<model>/`
    static func huggingFaceModelDirectories(
        cache: URL = AppPaths.huggingFaceCache
    ) -> [URL] {
        let manager = FileManager.default
        guard let repos = try? manager.contentsOfDirectory(
            at: cache, includingPropertiesForKeys: nil)
        else { return [] }

        var result: [URL] = []
        for repo in repos where repo.lastPathComponent.hasPrefix("models--") {
            let snapshots = repo.appendingPathComponent("snapshots")
            guard let revisions = try? manager.contentsOfDirectory(
                at: snapshots, includingPropertiesForKeys: nil) else { continue }
            for revision in revisions {
                result.append(contentsOf: modelDirectories(in: revision))
            }
        }
        return result
    }

    /// Through links: a linked model's folder holds a link a few bytes
    /// long, and the size shown is the model's.
    static func directorySize(of url: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: url.resolvingSymlinksInPath(), includingPropertiesForKeys: [.fileSizeKey])
        else { return 0 }

        var total: Int64 = 0
        for case let file as URL in enumerator {
            let size = (try? file.resolvingSymlinksInPath()
                .resourceValues(forKeys: [.fileSizeKey]))?.fileSize
            total += Int64(size ?? 0)
        }
        return total
    }

    // MARK: Models from elsewhere

    public enum LinkError: LocalizedError {
        case notASpeechModel
        case notALanguageModel
        case alreadyInstalled(String)

        public var errorDescription: String? {
            switch self {
            case .notASpeechModel:
                return "That folder holds no compiled Core ML model. A WhisperKit model "
                    + "is a folder with AudioEncoder.mlmodelc and TextDecoder.mlmodelc in it."
            case .notALanguageModel:
                return "A summarization model is one .gguf file."
            case .alreadyInstalled(let id):
                return "A model named \(id) is already installed."
            }
        }
    }

    /// Makes a model already on disk one of Clio's, without copying it:
    /// a symbolic link in the models folder — to the folder, for a
    /// WhisperKit model; to the file, inside a folder of its own, for a
    /// GGUF — so discovery, selection and the rows in Settings see it like
    /// any other. Delete removes the link and nothing else.
    @discardableResult
    public func link(_ source: URL, as kind: ModelKind) throws -> InstalledModel {
        let manager = FileManager.default
        let name: String
        var isDirectory: ObjCBool = false
        guard manager.fileExists(atPath: source.path, isDirectory: &isDirectory) else {
            throw kind == .speech ? LinkError.notASpeechModel : LinkError.notALanguageModel
        }
        switch kind {
        case .speech:
            guard isDirectory.boolValue, Self.kind(of: source) == .speech,
                  Self.modelDirectories(in: source.deletingLastPathComponent())
                      .contains(where: { $0.lastPathComponent == source.lastPathComponent })
            else { throw LinkError.notASpeechModel }
            name = source.lastPathComponent
        case .language:
            guard !isDirectory.boolValue, source.pathExtension.lowercased() == "gguf"
            else { throw LinkError.notALanguageModel }
            name = source.deletingPathExtension().lastPathComponent
        case .speaker:
            // One set, downloaded; there is nothing of the user's to add.
            throw LinkError.notASpeechModel
        }
        let destination = modelsDirectory.appendingPathComponent(name)
        guard !manager.fileExists(atPath: destination.path),
              (try? destination.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink != true
        else { throw LinkError.alreadyInstalled(name) }
        try manager.createDirectory(at: modelsDirectory, withIntermediateDirectories: true)
        switch kind {
        case .speech:
            try manager.createSymbolicLink(at: destination, withDestinationURL: source)
        case .language, .speaker:
            try manager.createDirectory(at: destination, withIntermediateDirectories: true)
            try manager.createSymbolicLink(at: destination.appendingPathComponent(source.lastPathComponent),
                                           withDestinationURL: source)
        }
        refreshInstalled()
        guard let installed = installedModel(id: name) else { throw LinkError.alreadyInstalled(name) }
        return installed
    }

    private func displayName(for id: String) -> String {
        catalog.first { $0.id == id }?.displayName ?? id
    }

    // MARK: Download

    public func isDownloading(_ id: String) -> Bool {
        downloads[id] != nil
    }

    public func download(_ model: CatalogModel) {
        guard tasks[model.id] == nil, !isInstalled(model.id) else { return }

        failures[model.id] = nil
        downloads[model.id] = DownloadProgress(receivedBytes: 0, totalBytes: 0,
                                               completedFiles: 0, totalFiles: 0)

        tasks[model.id] = Task { [weak self] in
            await self?.performDownload(model)
        }
    }

    public func cancel(_ id: String) {
        tasks[id]?.cancel()
        tasks[id] = nil
        downloads[id] = nil
        // A cancelled download leaves a partial folder that would otherwise
        // read as installed on the next scan.
        try? FileManager.default.removeItem(
            at: modelsDirectory.appendingPathComponent(id))
        refreshInstalled()
    }

    /// Where the tokenizer for an installed model lives.
    ///
    /// A subfolder rather than the model folder itself: the tokenizer repo has
    /// its own `config.json`, and dropping that next to WhisperKit's would
    /// overwrite it.
    public nonisolated static func tokenizerDirectory(for model: InstalledModel) -> URL {
        model.url.appendingPathComponent("tokenizer", isDirectory: true)
    }

    /// Model weights only — the tokenizer repo also carries PyTorch, TF and
    /// ONNX copies of the model that we have no use for.
    static let weightExtensions: Set<String> = [
        "bin", "safetensors", "msgpack", "h5", "onnx", "ot", "pt", "ckpt",
    ]

    /// What is left over for everything else once a model is on disk. A
    /// download that fills the volume to the last byte leaves a Mac that
    /// cannot save a meeting.
    static let diskHeadroom: Int64 = 500_000_000

    public struct NotEnoughDisk: LocalizedError, Equatable {
        public var needed: Int64
        public var free: Int64

        public var errorDescription: String? {
            let format = ByteCountFormatter()
            format.countStyle = .file
            return "Not enough disk space: this model needs "
                + "\(format.string(fromByteCount: needed)) and "
                + "\(format.string(fromByteCount: free)) is free."
        }
    }

    /// The volume's free space as the Finder counts it: what can be made
    /// available for something the user asked for, purgeable space included.
    nonisolated static func freeBytes(at url: URL) -> Int64? {
        var folder = url
        // The models folder may not exist before the first download.
        while !FileManager.default.fileExists(atPath: folder.path), folder.path != "/" {
            folder.deleteLastPathComponent()
        }
        let values = try? folder.resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    /// Throws when `bytes` more would not fit beside `diskHeadroom`. A
    /// volume that does not say how much it has is not a reason to refuse.
    func checkDisk(for bytes: Int64) throws {
        guard bytes > 0, let free = freeBytes(modelsDirectory) else { return }
        if free < bytes + Self.diskHeadroom {
            throw NotEnoughDisk(needed: bytes, free: free)
        }
    }

    private func performDownload(_ model: CatalogModel) async {
        defer { tasks[model.id] = nil }

        do {
            var files = try await transport.list(repo: model.repo, path: model.repoPath)
                .map { (file: $0, subdirectory: String?.none) }
            // A single-file model: the repo's root holds every quantization
            // of it, and one is wanted.
            if let fileName = model.fileName {
                files = files.filter { $0.file.path == fileName }
                guard !files.isEmpty else { throw ModelTransportError.emptyListing }
            }
            // A repo that holds more than the model: only what is named.
            if model.files != nil {
                files = files.filter { model.wants(path: $0.file.path) }
                guard !files.isEmpty else { throw ModelTransportError.emptyListing }
            }
            // The speaker models: the folders of their repo this Mac loads,
            // out of every variant it holds.
            if model.kind == .speaker {
                files = files.filter { SpeakerModels.wants(path: $0.file.path) }
                guard !files.isEmpty else { throw ModelTransportError.emptyListing }
            }

            if let tokenizerRepo = model.tokenizerRepo {
                let tokenizerFiles = try await transport.list(repo: tokenizerRepo, path: "")
                    .filter { file in
                        let ext = (file.path as NSString).pathExtension.lowercased()
                        return !Self.weightExtensions.contains(ext)
                    }
                files.append(contentsOf: tokenizerFiles.map { (file: $0, subdirectory: "tokenizer") })
            }

            let total = files.reduce(Int64(0)) { $0 + $1.file.size }
            // Captured as a plain Int: the progress callback is @Sendable, and
            // reaching into `files` from inside it would send a non-Sendable
            // array across isolation.
            let fileCount = files.count
            downloads[model.id] = DownloadProgress(
                receivedBytes: 0, totalBytes: total,
                completedFiles: 0, totalFiles: fileCount)

            let destinationRoot = modelsDirectory.appendingPathComponent(model.id)

            // Paths in the listing are repo-relative and start with the
            // model id; strip it so the folder is not nested twice.
            func destination(of entry: (file: RemoteFile, subdirectory: String?)) -> URL {
                let path = entry.file.path
                let relative = path.hasPrefix(model.id + "/")
                    ? String(path.dropFirst(model.id.count + 1))
                    : path
                return entry.subdirectory
                    .map { destinationRoot.appendingPathComponent($0)
                                          .appendingPathComponent(relative) }
                    ?? destinationRoot.appendingPathComponent(relative)
            }
            func isComplete(_ entry: (file: RemoteFile, subdirectory: String?)) -> Bool {
                let existing = try? destination(of: entry).resourceValues(forKeys: [.fileSizeKey])
                return existing.map { Int64($0.fileSize ?? 0) == entry.file.size } ?? false
            }

            // Asked before the first byte, of what is still to come: a
            // download that runs out of room fails gigabytes in, with an
            // error that does not say why.
            let missing = files.filter { !isComplete($0) }.reduce(Int64(0)) { $0 + $1.file.size }
            do {
                try checkDisk(for: missing)
            } catch {
                // Not the general failure below: that clears the folder, and
                // files already here are a download to resume once there
                // is room.
                downloads[model.id] = nil
                failures[model.id] = error.localizedDescription
                return
            }

            try FileManager.default.createDirectory(
                at: destinationRoot, withIntermediateDirectories: true)

            var completedBytes: Int64 = 0

            for (index, entry) in files.enumerated() {
                try Task.checkCancellation()
                let file = entry.file
                let destination = destination(of: entry)

                // Already there and the right size — a retry after a failure
                // resumes at file granularity rather than starting over.
                if isComplete(entry) {
                    completedBytes += file.size
                    downloads[model.id] = DownloadProgress(
                        receivedBytes: completedBytes, totalBytes: total,
                        completedFiles: index + 1, totalFiles: fileCount)
                    continue
                }

                let base = completedBytes
                let sourceRepo = entry.subdirectory == nil
                    ? model.repo
                    : (model.tokenizerRepo ?? model.repo)
                try await transport.download(
                    repo: sourceRepo, file: file, to: destination
                ) { [weak self] received in
                    Task { @MainActor [weak self] in
                        guard let self, self.downloads[model.id] != nil else { return }
                        self.downloads[model.id] = DownloadProgress(
                            receivedBytes: base + received, totalBytes: total,
                            completedFiles: index, totalFiles: fileCount)
                    }
                }

                completedBytes += file.size
                downloads[model.id] = DownloadProgress(
                    receivedBytes: completedBytes, totalBytes: total,
                    completedFiles: index + 1, totalFiles: fileCount)
            }

            downloads[model.id] = nil
            refreshInstalled()

        } catch is CancellationError {
            downloads[model.id] = nil
        } catch {
            downloads[model.id] = nil
            failures[model.id] = error.localizedDescription
            // Partial folders are cleared so they cannot be mistaken for an
            // install; the next attempt starts clean.
            try? FileManager.default.removeItem(
                at: modelsDirectory.appendingPathComponent(model.id))
            refreshInstalled()
        }
    }

    // MARK: Delete

    public enum DeleteError: LocalizedError {
        case notOurs

        public var errorDescription: String? {
            "That model lives in the shared Hugging Face cache. Clio "
            + "will not delete it, because other tools may be using it."
        }
    }

    /// Only ever deletes from our own models directory. A model discovered in
    /// the shared cache belongs to whatever put it there; a linked model's
    /// link is ours, and the model behind it is left alone.
    public func delete(_ model: InstalledModel) throws {
        guard canDelete(model) else { throw DeleteError.notOurs }
        try FileManager.default.removeItem(at: model.url)
        refreshInstalled()
    }

    public func canDelete(_ model: InstalledModel) -> Bool {
        Self.isDescendant(model.url, of: modelsDirectory)
    }

    /// Containment by path components, not by string prefix.
    ///
    /// A string prefix gets this wrong twice: FileManager hands back resolved
    /// paths (`/private/var/…`) where our own URL is still the symlink
    /// (`/var/…`), and `…/models` is a textual prefix of `…/models-backup`.
    /// Deleting is destructive, so it does not get to be approximately right.
    ///
    /// The parent is resolved, the last component is not: a linked model is
    /// a symlink in our folder, and resolving it would point outside — at
    /// the user's copy, which is exactly what must not be deleted, and is
    /// not, because removing a link removes the link.
    static func isDescendant(_ url: URL, of directory: URL) -> Bool {
        let root = directory.resolvingSymlinksInPath()
            .standardizedFileURL.pathComponents
        let target = url.deletingLastPathComponent().resolvingSymlinksInPath()
            .standardizedFileURL.pathComponents + [url.lastPathComponent]
        guard target.count > root.count else { return false }
        return Array(target.prefix(root.count)) == root
    }
}
