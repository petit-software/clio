import Carbon.HIToolbox
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers
import ClioCore

/// One pane of Settings: a row of the sidebar and the page it shows.
enum SettingsPane: String, CaseIterable, Identifiable {
    case general, model, audio, transcription, output, meetings, dayview
    case about, feedback, developer

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .model: "Model"
        case .audio: "Audio"
        case .transcription: "Transcription"
        case .output: "Output"
        case .meetings: "Meetings"
        case .dayview: "Day View"
        case .about: "About"
        case .feedback: "Feedback"
        case .developer: "Developer"
        }
    }

    /// The glyph on the row's tile. Developer has no drawing of its own —
    /// it is in no release — and takes a symbol.
    var glyph: Path? {
        switch self {
        case .general: SettingsIcon.general
        case .model: SettingsIcon.model
        case .audio: SettingsIcon.audio
        case .transcription: SettingsIcon.transcription
        case .output: SettingsIcon.output
        case .meetings: SettingsIcon.meetings
        case .dayview: SettingsIcon.dayView
        case .about: SettingsIcon.about
        case .feedback: SettingsIcon.feedback
        case .developer: nil
        }
    }

    /// The tile's colour.
    var tint: Color {
        switch self {
        case .general: Color(red: 0.56, green: 0.56, blue: 0.58)
        case .model: Color(red: 0.55, green: 0.36, blue: 0.90)
        case .audio: Color(red: 0.98, green: 0.55, blue: 0.20)
        case .transcription: Color(red: 0.20, green: 0.52, blue: 0.96)
        case .output: Color(red: 0.24, green: 0.74, blue: 0.42)
        case .meetings: Color(red: 0.94, green: 0.30, blue: 0.32)
        case .dayview: Color(red: 0.16, green: 0.68, blue: 0.78)
        case .about: Color(red: 0.45, green: 0.45, blue: 0.47)
        case .feedback: Color(red: 0.90, green: 0.36, blue: 0.62)
        case .developer: Color(red: 0.36, green: 0.34, blue: 0.90)
        }
    }

    /// The sidebar, top to bottom, a rule between each group. Developer is
    /// there only in builds that are not releases.
    @MainActor static var groups: [[SettingsPane]] {
        var groups: [[SettingsPane]] = [
            [.general, .model, .audio, .feedback, .transcription, .output, .meetings, .dayview, .about],
        ]
        if AppCoordinator.isDeveloperBuild { groups.append([.developer]) }
        return groups
    }
}

/// Settings: the panes down a sidebar, the picked one beside it under its
/// name, and back and forward through the panes visited.
public struct SettingsView: View {
    @Bindable var coordinator: AppCoordinator

    public init(coordinator: AppCoordinator) { self.coordinator = coordinator }

    /// The pane showing. Starts on General, or — for the CLIO_SETTINGS_SHOW
    /// tool — the one CLIO_SETTINGS_TAB names.
    @State private var pane: SettingsPane = {
        #if DEBUG
        let named = ProcessInfo.processInfo.environment["CLIO_SETTINGS_TAB"]
            .flatMap(SettingsPane.init(rawValue:))
        if let named, SettingsPane.groups.joined().contains(named) { return named }
        #endif
        return .general
    }()

    /// The panes left behind, oldest first, and those gone back from.
    @State private var behind: [SettingsPane] = []
    @State private var ahead: [SettingsPane] = []

    /// For the CLIO_SETTINGS_SHOW tool: CLIO_SETTINGS_HEIGHT makes the
    /// window tall enough to show a whole pane, which nothing there can
    /// scroll.
    private static let toolHeight: CGFloat? =
        ProcessInfo.processInfo.environment["CLIO_SETTINGS_HEIGHT"]
            .flatMap(Double.init).map { CGFloat($0) }

    public var body: some View {
        NavigationSplitView(columnVisibility: .constant(.all)) {
            SettingsSidebar(selection: pane, select: open)
                // In the traffic lights' place, which the window hides
                // (`UnifiedToolbar`): one ✕ on glass. Laid over the top
                // safe area, as the library's toast is — as a toolbar
                // item it joined the arrows' capsule across the divide.
                .overlay(alignment: .topLeading) {
                    SettingsCloseButton()
                        // The search field's leading edge, and the
                        // arrows' centre line across the divide.
                        .padding(.leading, 10)
                        .padding(.top, 8)
                        .ignoresSafeArea(edges: .top)
                }
                .toolbar(removing: .sidebarToggle)
                // After the toolbar modifier, or it is not read — as on the
                // library's sidebar.
                .navigationSplitViewColumnWidth(220)
        } detail: {
            page
                .softTopEdge()
                .navigationTitle(pane.title)
                .toolbar {
                    ToolbarItem(placement: .navigation) {
                        // One item, so one capsule of glass round both.
                        HStack(spacing: 2) {
                            HistoryButton(icon: .chevronBack, help: "Back",
                                          isEnabled: !behind.isEmpty, action: goBack)
                            Divider().frame(height: 16)
                            HistoryButton(icon: .chevronForward, help: "Forward",
                                          isEnabled: !ahead.isEmpty, action: goForward)
                        }
                        .padding(.horizontal, 4)
                    }
                }
        }
        .frame(width: 800, height: Self.toolHeight ?? 540)
        .background(UnifiedToolbar())
        .floatingWindow()
    }

    @ViewBuilder
    private var page: some View {
        switch pane {
        case .general: GeneralTab(coordinator: coordinator)
        case .model: ModelTab(coordinator: coordinator)
        case .audio: AudioTab(coordinator: coordinator)
        case .transcription: TranscriptionTab(coordinator: coordinator)
        case .output: OutputTab(coordinator: coordinator)
        case .meetings: MeetingsTab(coordinator: coordinator)
        case .dayview: DayViewTab(coordinator: coordinator)
        case .about: AboutTab(coordinator: coordinator)
        case .feedback: FeedbackTab(coordinator: coordinator)
        case .developer: DeveloperTab(coordinator: coordinator)
        }
    }

    /// A pane picked in the sidebar: what was showing goes behind, and
    /// there is nothing ahead any more.
    private func open(_ next: SettingsPane) {
        guard next != pane else { return }
        behind.append(pane)
        ahead.removeAll()
        pane = next
    }

    private func goBack() {
        guard let last = behind.popLast() else { return }
        ahead.append(pane)
        pane = last
    }

    private func goForward() {
        guard let next = ahead.popLast() else { return }
        behind.append(pane)
        pane = next
    }
}

/// A Settings scene's toolbar is the tab bar's kind: the title alone on a
/// line and the items under it. Unified, the back and forward buttons and
/// the pane's name are one row. `windowToolbarStyle` on the scene changed
/// nothing; the window is told, and told again when SwiftUI has had its say.
private struct UnifiedToolbar: NSViewRepresentable {
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ nsView: Probe, context: Context) { nsView.apply() }

    final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
            DispatchQueue.main.async { [weak self] in self?.apply() }
        }

        func apply() {
            guard let window else { return }
            if window.toolbarStyle != .unified { window.toolbarStyle = .unified }
            // No traffic lights: Settings closes by the sidebar's ✕ (and
            // ⌘W), and was never to be minimized or zoomed. Hidden, not
            // removed — `performClose` wants a close button to exist.
            for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                window.standardWindowButton(kind)?.isHidden = true
            }
        }
    }
}

/// Settings' way out, where the traffic lights were, over the search
/// field: a ✕ on a disc of glass as high as the arrows' capsule in the
/// toolbar beside it — 36 points, measured off a capture — and on its
/// centre line.
private struct SettingsCloseButton: View {
    var body: some View {
        Button {
            NSApp.sendAction(#selector(NSWindow.performClose(_:)), to: nil, from: nil)
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.primary.opacity(0.75))
                .frame(width: 36, height: 36)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassDisc()
        .help("Close")
        .accessibilityLabel("Close")
    }
}

/// Back or forward: the one chevron, the ink when there is somewhere to go
/// and the chevron's grey when there is not.
private struct HistoryButton: View {
    let icon: LibraryIcon
    let help: String
    let isEnabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Chevron(icon: icon, size: 13,
                    colour: isEnabled ? Color.primary.opacity(0.75) : Color.primary.opacity(0.22))
                .frame(width: 28, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .help(help)
        .accessibilityLabel(help)
    }
}

/// The panes, each a coloured tile and its name, the one showing on a grey
/// ground; over them a search field, and while something is typed in it
/// the options it finds in their place — each opens the pane it is on.
private struct SettingsSidebar: View {
    let selection: SettingsPane
    let select: (SettingsPane) -> Void

    @State private var query: String =
        ProcessInfo.processInfo.environment["CLIO_SETTINGS_SEARCH"] ?? ""
    @FocusState private var isSearching: Bool

    private var isAsking: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        let found = SettingsOption.matching(query)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if isAsking {
                    results(found)
                } else {
                    panes
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .padding(.bottom, 10)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            SettingsSearchField(query: $query, isFocused: $isSearching) {
                if let first = found.first { select(first.pane) }
            }
            .padding(.horizontal, 10)
            .padding(.top, 2)
        }
        // ⌘F, as in the library window.
        .background {
            Button("Search") { isSearching = true }
                .keyboardShortcut("f")
                .opacity(0)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var panes: some View {
        let groups = SettingsPane.groups
        ForEach(Array(groups.enumerated()), id: \.offset) { index, group in
            if index > 0 {
                Divider()
                    .padding(.horizontal, 6)
                    .padding(.vertical, 10)
            }
            ForEach(group) { pane in
                Button { select(pane) } label: {
                    SettingsRow(pane: pane, isSelected: pane == selection)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(pane == selection ? .isSelected : [])
            }
        }
    }

    @ViewBuilder
    private func results(_ found: [SettingsOption]) -> some View {
        if found.isEmpty {
            Text("No Results")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.top, 24)
        }
        ForEach(found) { option in
            Button { select(option.pane) } label: {
                SettingsResultRow(option: option)
            }
            .buttonStyle(.plain)
        }
    }
}

/// The sidebar's search, a flat capsule: the library's magnifier, what
/// is typed, and a ✕ once there is something to clear. Return opens the first thing found;
/// Esc clears.
private struct SettingsSearchField: View {
    @Binding var query: String
    var isFocused: FocusState<Bool>.Binding
    let openFirst: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Glyph(icon: .search, size: 15)
                .foregroundStyle(.secondary)
            TextField("Search", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused(isFocused)
                .onSubmit(openFirst)
                .onExitCommand { query = "" }
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help("Clear")
                .accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        // Flat: a capsule of the ink at six parts in a hundred. It was
        // glass for an afternoon, under the ✕ that is.
        .background(Color.primary.opacity(0.06), in: Capsule())
    }
}

/// An option found: its pane's tile, its name, and the pane under it.
private struct SettingsResultRow: View {
    let option: SettingsOption
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 10) {
            SettingsTile(pane: option.pane)
            VStack(alignment: .leading, spacing: 1) {
                Text(option.name)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary.opacity(0.85))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(option.pane.title)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(isHovered ? 0.05 : 0)))
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
    }
}

private struct SettingsRow: View {
    let pane: SettingsPane
    let isSelected: Bool
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 10) {
            SettingsTile(pane: pane)
            Text(pane.title)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.primary.opacity(0.85))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .frame(height: 36)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(isSelected ? 0.09 : isHovered ? 0.04 : 0)))
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
    }
}

/// A pane's glyph, white on a rounded square of its colour, lighter at the
/// top than at the foot.
private struct SettingsTile: View {
    let pane: SettingsPane

    var body: some View {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(LinearGradient(colors: [pane.tint.opacity(0.78), pane.tint],
                                 startPoint: .top, endPoint: .bottom))
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(.white.opacity(0.18), lineWidth: 0.5)
            }
            .overlay {
                if let glyph = pane.glyph {
                    // The 24-point box at 14.
                    glyph.applying(CGAffineTransform(scaleX: 14.0 / 24, y: 14.0 / 24))
                        .fill(.white)
                        .frame(width: 14, height: 14)
                } else {
                    Image(systemName: "hammer.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: 24, height: 24)
            .shadow(color: .black.opacity(0.10), radius: 1, y: 0.5)
            .accessibilityHidden(true)
    }
}

/// The Developer pane: every popup, on request. Only in builds that are
/// not releases.
private struct DeveloperTab: View {
    let coordinator: AppCoordinator

    var body: some View {
        Form {
            DeveloperSection(coordinator: coordinator)
        }
        .formStyle(.grouped)
    }
}

// MARK: - General

private struct GeneralTab: View {
    @Bindable var coordinator: AppCoordinator

    var body: some View {
        Form {
            Section {
                LabeledContent("Shortcut") {
                    HotkeyRecorder(
                        coordinator: coordinator,
                        hotkey: Binding(
                            get: { coordinator.settingsStore.settings.hotkey },
                            set: { coordinator.settingsStore.settings.hotkey = $0 ?? .defaultHotkey }),
                        other: coordinator.settingsStore.settings.secondaryHotkey,
                        fallback: .defaultHotkey)
                }

                // Both chords are live at once. This one is here because fn
                // is the obvious dictation key on an Apple keyboard and does
                // not exist on anyone else's.
                LabeledContent("Alternate shortcut") {
                    HotkeyRecorder(
                        coordinator: coordinator,
                        hotkey: Binding(
                            get: { coordinator.settingsStore.settings.secondaryHotkey },
                            set: { coordinator.settingsStore.settings.secondaryHotkey = $0 }),
                        other: coordinator.settingsStore.settings.hotkey)
                }

                Picker("Mode", selection: Binding(
                    get: { coordinator.settingsStore.settings.hotkeyMode },
                    set: {
                        coordinator.settingsStore.settings.hotkeyMode = $0
                        coordinator.applySettings()
                    })) {
                    ForEach(HotkeyMode.allCases, id: \.self) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.radioGroup)

                if let warning = keyboardWarning {
                    Label(warning, systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
            } footer: {
                Text("Either shortcut starts a dictation. A shortcut can be "
                     + "up to three keys held together. Set an alternate for "
                     + "a keyboard that lacks the key the first one uses.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Section {
                LaunchAtLoginToggle(coordinator: coordinator)

                Toggle("Show icon in menu bar", isOn: Binding(
                    get: { coordinator.settingsStore.settings.showMenuBarIcon },
                    set: { coordinator.settingsStore.settings.showMenuBarIcon = $0 }))
            }

            Section {
                PermissionBanner(coordinator: coordinator)
            } header: {
                Text("Permissions")
            } footer: {
                Text("Clio needs the microphone to hear you, and Accessibility "
                     + "to see its shortcut, paste into the app you are typing "
                     + "in, and read the names in a call's window.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    /// `fn` only reports on Apple keyboards. Said once, and not at all when
    /// an alternate covers the other kind.
    private var keyboardWarning: String? {
        let settings = coordinator.settingsStore.settings
        let needsApple = settings.hotkeys.map(\.requiresAppleKeyboard)
        guard needsApple.contains(true) else { return nil }
        if needsApple.allSatisfy({ $0 }) {
            return settings.secondaryHotkey == nil
                ? "The fn (Globe) key only reports on Apple keyboards. "
                    + "Add an alternate shortcut for other keyboards."
                : "The fn (Globe) key only reports on Apple keyboards."
        }
        return nil
    }

}

/// "Launch at login", in General and again in Day View, where showing the
/// day on startup depends on it.
///
/// Reads the login item itself, not the stored flag. The two drift: the
/// registration is per bundle identifier, so a rename strands it, and the
/// user then sees a switch that is on while nothing launches. A control
/// that lies about the system is worse than one that is simply off.
struct LaunchAtLoginToggle: View {
    let coordinator: AppCoordinator
    var title = "Launch at login"

    var body: some View {
        // Read here, so that mirroring the outcome into the settings below
        // draws the switch again.
        let _ = coordinator.settingsStore.settings.launchAtLogin
        Toggle(title, isOn: Binding(
            get: { SMAppService.mainApp.status == .enabled },
            set: { setLaunchAtLogin($0) }))
        if SMAppService.mainApp.status == .requiresApproval {
            Text("Waiting for approval in System Settings ▸ General ▸ Login Items.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            // The toggle reads the service, so a failure here needs no undo —
            // it will simply show what actually happened.
        }
        // Mirrored so the stored settings still describe the install.
        coordinator.settingsStore.settings.launchAtLogin =
            SMAppService.mainApp.status == .enabled
    }
}

// MARK: - Model

private struct ModelTab: View {
    @Bindable var coordinator: AppCoordinator
    @State private var deleteError: String?
    @State private var confirmingForget = false

    private var models: ModelManager { coordinator.models }

    /// "12 voices kept, of 4 people."
    static func voicesKept(_ kept: (voices: Int, people: Int)) -> String {
        guard kept.voices > 0 else { return "No voices kept yet" }
        let voices = kept.voices == 1 ? "1 voice kept" : "\(kept.voices) voices kept"
        guard kept.people > 0 else { return voices + ", none with a name" }
        return voices + (kept.people == 1 ? ", of 1 person" : ", of \(kept.people) people")
    }

    var body: some View {
        Form {
            Section {
                ForEach(models.otherInstalled(.speech)) { installed in
                    LocalModelRow(coordinator: coordinator, installed: installed,
                                  isActive: coordinator.settingsStore.settings.activeModelID == installed.id,
                                  makeActive: { coordinator.settingsStore.settings.activeModelID = installed.id },
                                  deleted: {
                                      if coordinator.settingsStore.settings.activeModelID == installed.id {
                                          coordinator.settingsStore.settings.activeModelID = nil
                                      }
                                  },
                                  deleteError: $deleteError)
                }
                ForEach(models.listedCatalog(.speech)) { model in
                    ModelRow(coordinator: coordinator,
                             model: model,
                             isActive: coordinator.settingsStore.settings.activeModelID == model.id,
                             makeActive: { coordinator.settingsStore.settings.activeModelID = model.id },
                             deleted: {
                                 if coordinator.settingsStore.settings.activeModelID == model.id {
                                     coordinator.settingsStore.settings.activeModelID = nil
                                 }
                             },
                             deleteError: $deleteError)
                }
                AddModelButton(coordinator: coordinator, kind: .speech, problem: $deleteError)
            } header: {
                Text("Transcription model")
            } footer: {
                Text("What dictation and meetings are transcribed with, on the Neural Engine. "
                     + "Models are downloaded once and run entirely on this Mac. Clio also "
                     + "finds models other tools have already downloaded to the shared "
                     + "Hugging Face cache, and a WhisperKit model folder anywhere on disk "
                     + "can be added without copying it.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Section {
                SystemSummaryModelRow(coordinator: coordinator)
                ForEach(models.otherInstalled(.language)) { installed in
                    LocalModelRow(coordinator: coordinator, installed: installed,
                                  isActive: coordinator.settingsStore.settings.summaryModelID == installed.id,
                                  makeActive: { coordinator.settingsStore.settings.summaryModelID = installed.id },
                                  deleted: {
                                      if coordinator.settingsStore.settings.summaryModelID == installed.id {
                                          coordinator.settingsStore.settings.summaryModelID = nil
                                      }
                                  },
                                  deleteError: $deleteError)
                }
                ForEach(models.listedCatalog(.language)) { model in
                    ModelRow(coordinator: coordinator,
                             model: model,
                             isActive: coordinator.settingsStore.settings.summaryModelID == model.id,
                             makeActive: { coordinator.settingsStore.settings.summaryModelID = model.id },
                             deleted: {
                                 if coordinator.settingsStore.settings.summaryModelID == model.id {
                                     coordinator.settingsStore.settings.summaryModelID = nil
                                 }
                             },
                             deleteError: $deleteError)
                }
                AddModelButton(coordinator: coordinator, kind: .language, problem: $deleteError)
            } header: {
                Text("Summarization model")
            } footer: {
                Text("What writes a meeting's summary. Apple Intelligence needs no download "
                     + "and reads the transcript in pieces; a downloaded model holds a whole "
                     + "meeting at once, so its notes are more complete and better organised, "
                     + "and the first summary after a while takes a few seconds longer while "
                     + "it loads. Any GGUF already on disk can be added without copying it. "
                     + "Any meeting can be summarized again with the model chosen here, from "
                     + "the ⋯ menu in its window.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Section {
                ForEach(models.listedCatalog(.speaker)) { model in
                    ModelRow(coordinator: coordinator,
                             model: model,
                             isActive: models.isInstalled(model.id),
                             makeActive: {},
                             deleted: {},
                             deleteError: $deleteError)
                }
                if models.isInstalled(ModelCatalog.speakerModelID) {
                    Toggle("Recognise voices from earlier meetings", isOn: Binding(
                        get: { coordinator.settingsStore.settings.rememberVoices },
                        set: { coordinator.settingsStore.settings.rememberVoices = $0 }))
                    LabeledContent {
                        Button("Forget All Voices…") { confirmingForget = true }
                            .disabled(coordinator.rememberedVoices.voices == 0)
                    } label: {
                        Text(Self.voicesKept(coordinator.rememberedVoices))
                        Text("A voiceprint for each speaker of each meeting, on this Mac only, in "
                             + "Clio's own folder — never with the notes. Trashing a meeting "
                             + "removes its voices.")
                    }
                    .confirmationDialog("Forget every voice Clio has kept?",
                                        isPresented: $confirmingForget) {
                        Button("Forget All Voices", role: .destructive) {
                            coordinator.forgetAllVoices()
                        }
                    } message: {
                        Text("Names already in your transcripts stay. Later meetings start "
                             + "again from Speaker 1.")
                    }
                }
            } header: {
                Text("Speakers")
            } footer: {
                Text("With this installed, a meeting's transcript says who spoke — Speaker 1, "
                     + "Speaker 2 — instead of Others, and a summarization model names them where "
                     + "the conversation says who they are. Click a speaker in a transcript to "
                     + "name them yourself. The call's audio is kept only until the meeting "
                     + "ends, to tell the voices apart, and then deleted.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            if let deleteError {
                Section {
                    Label(deleteError, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                        .font(.callout)
                }
            }

            Section {
                Toggle("Keep model in memory", isOn: Binding(
                    get: { coordinator.settingsStore.settings.keepModelInMemory },
                    set: {
                        coordinator.settingsStore.settings.keepModelInMemory = $0
                        coordinator.modelResidencyChanged()
                    }))
                Text("Cold-loading a large model costs several seconds. Keeping "
                     + "it resident trades memory for latency. Off, the speech model is "
                     + "let go after each dictation and a summary model seconds after "
                     + "its last use.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            if models.installed(.speech).isEmpty {
                Section {
                    Label("Download a model to start dictating.",
                          systemImage: "arrow.down.circle.fill")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                LabeledContent("Folder") {
                    Text(AppPaths.modelsDirectory.path)
                        .font(.caption)
                        .textSelection(.enabled)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
                Button("Reveal in Finder") {
                    try? AppPaths.ensureDirectories()
                    NSWorkspace.shared.selectFile(
                        nil, inFileViewerRootedAtPath: AppPaths.modelsDirectory.path)
                }
            } header: {
                Text("On disk")
            }
        }
        .formStyle(.grouped)
        .onAppear { models.refreshInstalled() }
    }
}

/// "Add a Model You Have…": a WhisperKit folder or a GGUF somewhere on disk,
/// linked into the models folder rather than copied — see
/// `ModelManager.link`.
private struct AddModelButton: View {
    @Bindable var coordinator: AppCoordinator
    let kind: ModelKind
    @Binding var problem: String?

    var body: some View {
        Button(kind == .speech ? "Add a Model Folder You Have…" : "Add a GGUF You Have…") {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = kind == .speech
            panel.canChooseFiles = kind == .language
            panel.allowsMultipleSelection = false
            panel.prompt = "Add"
            panel.message = kind == .speech
                ? "Choose a WhisperKit model folder: one with AudioEncoder.mlmodelc and TextDecoder.mlmodelc in it."
                : "Choose a .gguf file. It stays where it is; Clio links to it."
            if kind == .language, let gguf = UTType(filenameExtension: "gguf") {
                panel.allowedContentTypes = [gguf]
            }
            guard panel.runModal() == .OK, let url = panel.url else { return }
            do {
                let installed = try coordinator.models.link(url, as: kind)
                problem = nil
                // Whoever added it wants it.
                switch kind {
                case .speech: coordinator.settingsStore.settings.activeModelID = installed.id
                case .language: coordinator.settingsStore.settings.summaryModelID = installed.id
                case .speaker: break
                }
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}

/// An installed model the catalog does not list — linked from elsewhere,
/// or found in the shared cache: its radio, name, size and where it is,
/// and Delete where the copy is ours to delete.
private struct LocalModelRow: View {
    @Bindable var coordinator: AppCoordinator
    let installed: InstalledModel
    let isActive: Bool
    let makeActive: () -> Void
    let deleted: () -> Void
    @Binding var deleteError: String?

    private var models: ModelManager { coordinator.models }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: isActive ? "largecircle.fill.circle" : "circle")
                .foregroundStyle(isActive ? Color.accentColor : .secondary)
                .onTapGesture(perform: makeActive)
            VStack(alignment: .leading, spacing: 2) {
                Text(installed.displayName).font(.body)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            if models.canDelete(installed) {
                Button {
                    do {
                        try models.delete(installed)
                        deleteError = nil
                        deleted()
                    } catch {
                        deleteError = error.localizedDescription
                    }
                } label: {
                    Image(systemName: "minus.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help(installed.isLinked ? "Remove from Clio; the model stays where it is"
                                         : "Delete \(installed.displayName)")
                .accessibilityLabel("Remove \(installed.displayName)")
            } else {
                Image(systemName: "externaldrive")
                    .foregroundStyle(.tertiary)
                    .help("In the shared Hugging Face cache, so Clio will not delete it")
            }
        }
        .padding(.vertical, 2)
    }

    private var subtitle: String {
        let size = ModelRow.format(installed.sizeBytes)
        if installed.isLinked {
            let path = (installed.resolvedURL.path as NSString).abbreviatingWithTildeInPath
            return "\(size) · Linked from \(path)"
        }
        return models.canDelete(installed) ? "\(size) on disk" : "\(size) · Shared Hugging Face cache"
    }
}

/// The model built into macOS, as a row like the downloadable ones: chosen
/// the same way, with no download to offer.
private struct SystemSummaryModelRow: View {
    @Bindable var coordinator: AppCoordinator

    var body: some View {
        let chosen = coordinator.settingsStore.settings.summaryModelID == nil
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: chosen ? "largecircle.fill.circle" : "circle")
                .foregroundStyle(chosen ? Color.accentColor : .secondary)
                .onTapGesture {
                    if MeetingSummarizer.isAvailable {
                        coordinator.settingsStore.settings.summaryModelID = nil
                    }
                }
            VStack(alignment: .leading, spacing: 2) {
                Text("Apple Intelligence").font(.body)
                Text(MeetingSummarizer.isAvailable
                     ? "Built into macOS · No download · Reads the transcript in pieces"
                     : "Not available: needs macOS 26 with Apple Intelligence turned on")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.vertical, 2)
        .opacity(MeetingSummarizer.isAvailable ? 1 : 0.6)
    }
}

/// One model on offer: its radio, name and size, and a download, cancel or
/// delete control. The row does not know what being chosen means — the
/// speech model for dictation, or the language model for summaries — so the
/// tab that shows it says.
/// What the model is told when it writes a summary, or answers in the chat
/// about a meeting, to be changed.
///
/// Shows Clio's own instructions until something else is typed, and stores
/// nothing while the text is still those — so an install that never
/// touched them follows the default when a later version improves it.
private struct PromptEditor: View {
    @Bindable var coordinator: AppCoordinator
    /// "Instructions for the summary".
    let title: String
    /// Where Settings keeps the user's own, and what Clio's are.
    let setting: WritableKeyPath<ClioCore.Settings, String>
    let standard: String
    /// What else the model is given, and when a change is used.
    let caption: String
    /// CLIO_SETTINGS_PROMPT's value that opens this one (1 the summary's,
    /// chat the chat's): nothing else can click it in the tool.
    let tool: String
    @State private var isOpen = false

    private var isCustom: Bool {
        !coordinator.settingsStore.settings[keyPath: setting]
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var text: Binding<String> {
        Binding(
            get: { isCustom ? coordinator.settingsStore.settings[keyPath: setting] : standard },
            set: { coordinator.settingsStore.settings[keyPath: setting] = $0 == standard ? "" : $0 })
    }

    // Rows of the section, not a DisclosureGroup: in a grouped form one
    // drew its label, left room underneath, and never showed what was in it.
    var body: some View {
        LabeledContent {
            Button(isOpen ? "Done" : "Edit…") { isOpen.toggle() }
        } label: {
            Text(title)
            if isCustom {
                Text("Changed from Clio's own.")
            }
        }
        .onAppear(perform: openForTool)
        if isOpen {
            VStack(alignment: .leading, spacing: 8) {
                TextEditor(text: text)
                    .font(.system(.callout, design: .monospaced))
                    .frame(minHeight: 190)
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
                HStack(alignment: .firstTextBaseline) {
                    Text(caption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Reset to Default") {
                        coordinator.settingsStore.settings[keyPath: setting] = ""
                    }
                    .disabled(!isCustom)
                }
            }
        }
    }

    private func openForTool() {
        if ProcessInfo.processInfo.environment["CLIO_SETTINGS_PROMPT"] == tool { isOpen = true }
    }
}

struct ModelRow: View {
    @Bindable var coordinator: AppCoordinator
    let model: CatalogModel
    let isActive: Bool
    let makeActive: () -> Void
    /// Run after the model is deleted, to drop a selection that named it.
    let deleted: () -> Void
    @Binding var deleteError: String?

    private var models: ModelManager { coordinator.models }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                // The active model is chosen by selecting an installed row,
                // rather than a separate picker that can point at nothing.
                // The speaker models are one set: installed or not, with
                // nothing to choose between, so a tick and no radio button.
                if model.kind == .speaker {
                    Image(systemName: installed != nil ? "checkmark.circle.fill" : "circle.dashed")
                        .foregroundStyle(installed != nil ? Color.accentColor : .secondary)
                } else {
                    Image(systemName: isActive ? "largecircle.fill.circle" : "circle")
                        .foregroundStyle(isActive ? Color.accentColor : .secondary)
                        .onTapGesture { if installed != nil { makeActive() } }
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(model.displayName).font(.body)
                        if isRecommended {
                            Text("Recommended for this Mac")
                                .font(.caption2.weight(.medium))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Color.accentColor.opacity(0.15), in: Capsule())
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let tooSmall {
                        Text(tooSmall)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
                // A model this Mac cannot carry is shown, so nobody goes
                // looking for it, and plainly not on offer.
                .opacity(tooSmall != nil && installed == nil ? 0.5 : 1)

                Spacer()
                controls
            }

            if let progress = models.downloads[model.id] {
                VStack(alignment: .leading, spacing: 2) {
                    ProgressView(value: progress.fraction)
                    Text(progressLabel(progress))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let failure = models.failures[model.id] {
                Text(failure)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(.vertical, 2)
    }

    /// Symbols rather than words.
    ///
    /// Each row already carries a name, a size and a description, and three
    /// rows of it read as a wall. `help` keeps the meaning available to anyone
    /// who wants it, and to VoiceOver, which a bare glyph would otherwise
    /// leave with nothing to say.
    @ViewBuilder
    private var controls: some View {
        if models.isDownloading(model.id) {
            iconButton("xmark.circle.fill", "Cancel the download", .secondary) {
                models.cancel(model.id)
            }
        } else if let installed {
            if models.canDelete(installed) {
                iconButton("minus.circle.fill", "Delete \(model.displayName)", .secondary) {
                    delete(installed)
                }
            } else {
                // Not ours to delete, so there is no button to offer — see
                // ModelManager.canDelete.
                Image(systemName: "externaldrive")
                    .foregroundStyle(.tertiary)
                    .help("In the shared Hugging Face cache, so Clio will not delete it")
            }
        } else if tooSmall == nil {
            iconButton("arrow.down.circle.fill", "Download \(model.displayName)", .accentColor) {
                models.download(model)
            }
        }
    }

    /// Why this Mac cannot run the model, when it cannot. One already
    /// installed keeps its row and its Delete: it was put there on purpose.
    private var tooSmall: String? {
        let memory = ModelCatalog.memoryGB
        guard let minimum = model.minimumMemoryGB, !model.runs(onMemoryGB: memory) else { return nil }
        return "Needs \(minimum) GB of memory; this Mac has \(memory)."
    }

    private var isRecommended: Bool {
        ModelCatalog.recommended(model.kind, in: models.catalog)?.id == model.id
    }

    private func iconButton(_ symbol: String,
                            _ description: String,
                            _ tint: Color,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15))
                .foregroundStyle(tint)
        }
        .buttonStyle(.borderless)
        .help(description)
        .accessibilityLabel(description)
    }

    private var installed: InstalledModel? {
        models.installed.first { $0.id == model.id }
    }

    private var subtitle: String {
        // Speed and language are what speech and language models are
        // chosen by; there is one set of speaker models and nothing to choose.
        var parts = model.kind == .speaker ? [] : [model.tier.label, model.languages.label]
        if let installed {
            parts.append(Self.format(installed.sizeBytes) + " on disk")
        } else {
            parts.append(Self.format(model.approximateBytes) + " download")
        }
        if let note = model.note { parts.append(note) }
        return parts.joined(separator: " · ")
    }

    private func progressLabel(_ progress: DownloadProgress) -> String {
        "\(Self.format(progress.receivedBytes)) of "
        + "\(Self.format(progress.totalBytes)) · file "
        + "\(progress.completedFiles + 1) of \(progress.totalFiles)"
    }

    private func delete(_ installed: InstalledModel) {
        do {
            try models.delete(installed)
            deleteError = nil
            deleted()
        } catch {
            deleteError = error.localizedDescription
        }
    }

    static func format(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
}

// MARK: - Audio

private struct AudioTab: View {
    @Bindable var coordinator: AppCoordinator

    /// Picker tags cannot be nil, so "follow the system default" needs a
    /// sentinel. A CoreAudio UID never looks like this.
    private static let systemDefaultTag = "\u{0}system-default"

    private var defaultLabel: String {
        guard let systemDefault = coordinator.audioDevices.systemDefault else {
            return "System Default"
        }
        return "System Default (\(systemDefault.name))"
    }

    var body: some View {
        Form {
            Section {
                Picker("Microphone", selection: Binding(
                    get: { coordinator.selectedInputUID ?? Self.systemDefaultTag },
                    set: {
                        coordinator.selectInputDevice(
                            uid: $0 == Self.systemDefaultTag ? nil : $0)
                    })) {
                    Text(defaultLabel).tag(Self.systemDefaultTag)
                    Divider()
                    ForEach(coordinator.audioDevices.inputs) { device in
                        Label(device.name, systemImage: device.transport.symbolName)
                            .tag(device.id)
                    }
                    // A chosen-then-unplugged device keeps its row, or the
                    // picker would silently jump to something else.
                    if coordinator.selectedInputIsMissing,
                       let missing = coordinator.selectedInputUID {
                        Divider()
                        Text("Not connected").tag(missing)
                    }
                }

                LabeledContent("Level") {
                    if coordinator.inputLevelNeedsAsking {
                        // Not opened just for being looked at: see
                        // `AudioTransport.opensQuietly`.
                        Button("Show Level") { coordinator.askForInputLevel() }
                            .controlSize(.small)
                    } else {
                        InputLevelBar(coordinator: coordinator)
                    }
                }
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if case .failed(let reason) = coordinator.levelMonitorStatus {
                        Label(reason, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                    if coordinator.selectedInputIsMissing {
                        Label("That microphone is not connected. Clio will "
                              + "use the system default until it is back.",
                              systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                    // The spec asks the picker to carry this (§9).
                    if coordinator.effectiveInputDevice?.transport.degradesPlayback == true {
                        Label("Recording from a Bluetooth microphone switches "
                              + "the headset into call mode, so anything you "
                              + "are listening to drops in quality while you "
                              + "dictate. Keeping the headset as output and "
                              + "dictating into the built-in microphone avoids "
                              + "it.",
                              systemImage: "wave.3.right")
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            }

            Section {
                Toggle("Trim silence before transcribing", isOn: Binding(
                    get: { coordinator.settingsStore.settings.voiceActivityDetection },
                    set: { coordinator.settingsStore.settings.voiceActivityDetection = $0 }))

                if coordinator.settingsStore.settings.voiceActivityDetection {
                    LabeledContent("Sensitivity") {
                        Slider(value: Binding(
                            get: { coordinator.settingsStore.settings.vadSensitivity },
                            set: { coordinator.settingsStore.settings.vadSensitivity = $0 }),
                               in: 0...1)
                        .frame(width: 160)
                    }
                    Text("Silence at either end is cut before transcribing, "
                         + "which is faster. Raise the sensitivity if quiet "
                         + "speech is being clipped. The taller mark on the "
                         + "level above is where speech begins.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                LabeledContent("Maximum length") {
                    // Minutes, not seconds. The cap runs to ten minutes, and
                    // in five-second steps that was 120 clicks from end to end
                    // for a number nobody sets to the second.
                    Stepper(
                        RecordingLimit.label(seconds:
                            coordinator.settingsStore.settings.maxRecordingSeconds),
                        value: Binding(
                            get: {
                                RecordingLimit.minutes(
                                    seconds: coordinator.settingsStore.settings.maxRecordingSeconds)
                            },
                            set: {
                                coordinator.settingsStore.settings.maxRecordingSeconds =
                                    RecordingLimit.seconds(minutes: $0)
                            }),
                        in: RecordingLimit.range, step: 1)
                }
            }
        }
        .formStyle(.grouped)
        .background(OnScreenProbe { coordinator.setInputLevelOnShow($0) })
    }
}

/// The microphone's level as a row of ticks, the way System Settings draws
/// its own.
///
/// Ticks and not a `ProgressView`: a progress bar eases towards every new
/// value, which at thirty values a second meant it was always still on its
/// way to where the voice had been a moment ago. A tick is lit or it is not.
///
/// A view of its own so that only this redraws thirty times a second, and
/// not the form around it.
private struct InputLevelBar: View {
    let coordinator: AppCoordinator

    private static let ticks = 15

    var body: some View {
        let level = Double(coordinator.inputMeter)
        let lit = Int((level * Double(Self.ticks)).rounded())
        // Where speech begins, by the Sensitivity slider below: sound
        // short of the mark is heard and trimmed as silence, so it lights
        // grey; past it, it is kept, and lights in the accent. With
        // trimming off there is no mark and everything counts.
        let settings = coordinator.settingsStore.settings
        let mark: Int? = settings.voiceActivityDetection
            ? Int((Double(VoiceActivityTrimmer.meterPosition(
                ofLoudness: VoiceActivityTrimmer.energyThreshold(for: settings.vadSensitivity)))
                   * Double(Self.ticks)).rounded())
            : nil
        HStack(spacing: 3) {
            ForEach(0..<Self.ticks, id: \.self) { tick in
                let counts = mark.map { tick >= $0 } ?? true
                Capsule()
                    .fill(tick >= lit ? AnyShapeStyle(.quaternary)
                          : counts ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .frame(width: 7, height: tick == mark ? 18 : 12)
            }
        }
        .frame(height: 18)
        .accessibilityElement()
        .accessibilityLabel("Microphone level")
        .accessibilityValue("\(Int(level * 100)) percent")
    }
}

/// Reports whether the view it sits behind can actually be seen.
///
/// `onAppear` and `onDisappear` are not enough to hang a live microphone on:
/// closing the Settings window does not reliably send the second, and a
/// microphone left open behind a closed window is the one thing this pane
/// must never do. This asks AppKit instead — is the view in a window, and is
/// any of that window on screen — and is told when either changes.
private struct OnScreenProbe: NSViewRepresentable {
    let onChange: (Bool) -> Void

    func makeNSView(context: Context) -> Probe { Probe(onChange: onChange) }
    func updateNSView(_ nsView: Probe, context: Context) { nsView.onChange = onChange }
    static func dismantleNSView(_ nsView: Probe, coordinator: ()) { nsView.report(false) }

    final class Probe: NSView {
        var onChange: (Bool) -> Void
        private var isOnScreen = false
        private var observers: [NSObjectProtocol] = []

        init(onChange: @escaping (Bool) -> Void) {
            self.onChange = onChange
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not used") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            if let window {
                for name in [NSWindow.didChangeOcclusionStateNotification,
                             NSWindow.didBecomeKeyNotification,
                             NSWindow.willCloseNotification] {
                    observers.append(NotificationCenter.default.addObserver(
                        forName: name, object: window, queue: .main
                    ) { [weak self] note in
                        let closing = note.name == NSWindow.willCloseNotification
                        MainActor.assumeIsolated {
                            self?.check(closing: closing)
                        }
                    })
                }
            }
            check(closing: false)
        }

        override func viewDidHide() {
            super.viewDidHide()
            check(closing: false)
        }

        override func viewDidUnhide() {
            super.viewDidUnhide()
            check(closing: false)
        }

        private func check(closing: Bool) {
            guard let window, !closing, !isHiddenOrHasHiddenAncestor else {
                report(false)
                return
            }
            report(window.isVisible && window.occlusionState.contains(.visible))
        }

        func report(_ onScreen: Bool) {
            guard onScreen != isOnScreen else { return }
            isOnScreen = onScreen
            onChange(onScreen)
        }
    }
}

// MARK: - Transcription

private struct TranscriptionTab: View {
    @Bindable var coordinator: AppCoordinator

    var body: some View {
        Form {
            Section {
                Picker("Language", selection: Binding(
                    get: { coordinator.settingsStore.settings.language ?? "auto" },
                    set: { coordinator.settingsStore.settings.language = $0 == "auto" ? nil : $0 })) {
                    Text("Auto-detect").tag("auto")
                    Text("English").tag("en")
                    Text("Dutch").tag("nl")
                    Text("German").tag("de")
                    Text("French").tag("fr")
                    Text("Spanish").tag("es")
                }

                Toggle("Translate to English", isOn: Binding(
                    get: { coordinator.settingsStore.settings.translateToEnglish },
                    set: { coordinator.settingsStore.settings.translateToEnglish = $0 }))
            }

            Section {
                TextEditor(text: Binding(
                    get: { coordinator.settingsStore.settings.customVocabulary.joined(separator: "\n") },
                    set: {
                        coordinator.settingsStore.settings.customVocabulary =
                            $0.components(separatedBy: .newlines)
                    }))
                .font(.system(.body, design: .monospaced))
                .frame(height: 100)
            } header: {
                Text("Custom vocabulary")
            } footer: {
                Text("One term per line. Fed to the model as an initial prompt so "
                     + "it spells names and jargon the way you do.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Output

private struct OutputTab: View {
    @Bindable var coordinator: AppCoordinator

    var body: some View {
        Form {
            Section {
                Picker("When finished", selection: Binding(
                    get: { coordinator.settingsStore.settings.outputAction },
                    set: { coordinator.settingsStore.settings.outputAction = $0 })) {
                    ForEach(OutputAction.allCases, id: \.self) { action in
                        Text(action.label).tag(action)
                    }
                }
                .pickerStyle(.radioGroup)

                if coordinator.settingsStore.settings.outputAction == .pasteAutomatically {
                    Picker("Method", selection: Binding(
                        get: { coordinator.settingsStore.settings.injectionMethod },
                        set: { coordinator.settingsStore.settings.injectionMethod = $0 })) {
                        ForEach(InjectionMethod.allCases, id: \.self) { method in
                            Text(method.label).tag(method)
                        }
                    }
                }
            } footer: {
                Text("The transcript always lands on the clipboard. Password "
                     + "fields and some terminals block synthetic keystrokes; "
                     + "there Clio copies instead and tells you.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Keep the transcript on the clipboard", isOn: Binding(
                    get: { coordinator.settingsStore.settings.keepTranscriptOnClipboard },
                    set: { coordinator.settingsStore.settings.keepTranscriptOnClipboard = $0 }))
            } footer: {
                Text(coordinator.settingsStore.settings.outputAction == .copyOnly
                     ? "Copying always leaves it there."
                     : "Pasting borrows the clipboard and puts back what was "
                       + "there. Turn this on to keep the transcript instead — "
                       + "at the cost of replacing whatever you had copied.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Trim trailing punctuation", isOn: Binding(
                    get: { coordinator.settingsStore.settings.trimTrailingPunctuation },
                    set: { coordinator.settingsStore.settings.trimTrailingPunctuation = $0 }))
                Toggle("Capitalize first letter", isOn: Binding(
                    get: { coordinator.settingsStore.settings.capitalizeFirstLetter },
                    set: { coordinator.settingsStore.settings.capitalizeFirstLetter = $0 }))
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Feedback

// MARK: - Meetings

private struct MeetingsTab: View {
    @Bindable var coordinator: AppCoordinator
    /// What the last check of the call-audio permission said.
    @State private var probe: SystemAudioProbe.Result?
    @State private var isProbing = false

    private var settings: ClioCore.Settings { coordinator.settingsStore.settings }

    var body: some View {
        Form {
            Section {
                LabeledContent("Save notes to") {
                    HStack(spacing: 6) {
                        Text(folderName)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)
                        Button("Choose…", action: chooseFolder)
                    }
                }
                if settings.meetingsFolderPath != nil {
                    Button("Use Documents ▸ Clio Meetings") {
                        coordinator.settingsStore.settings.meetingsFolderPath = nil
                        coordinator.meetingsFolderChanged()
                    }
                }
                Picker("Keep meeting audio", selection: Binding(
                    get: { settings.meetingAudio },
                    set: {
                        coordinator.settingsStore.settings.meetingAudio = $0
                        coordinator.sweepMeetingAudio()
                    })) {
                    ForEach(MeetingAudioRetention.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Text(settings.meetingAudio == .off
                     ? "A meeting's audio is deleted when it ends. Audio already kept stays "
                       + "until you delete it."
                     : "Both sides of a meeting are kept beside its notes as two audio files — "
                       + "about 14 MB an hour each — and play from the meeting's page: click a "
                       + "time in the transcript. Dictations made during a meeting are left out."
                       + (settings.meetingAudio == .month
                          ? " Deleted after 30 days; the notes and transcript stay." : ""))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Toggle("Offer to take notes when a call starts", isOn: Binding(
                    get: { settings.meetingDetection },
                    set: { coordinator.settingsStore.settings.meetingDetection = $0 }))
                Toggle("Read names from the call window", isOn: Binding(
                    get: { settings.readsCallWindow },
                    set: { coordinator.settingsStore.settings.readsCallWindow = $0 }))
                Text(coordinator.permissions.accessibility == .granted
                     ? "In a Zoom call, a Google Meet call in a browser or a Slack huddle, who "
                        + "is on it and who is speaking are read from the call's window, so the "
                        + "transcript says who spoke. Only the names it shows are read, on this "
                        + "Mac; nothing on screen is recorded."
                     : "Needs the Accessibility permission, in Settings ▸ General. Who is on a "
                        + "call and who is speaking are read from the call's window: Zoom, "
                        + "Google Meet in a browser, a Slack huddle.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Toggle("Read who is on the call from pictures of its window", isOn: Binding(
                    get: { settings.readsCallScreen },
                    set: {
                        coordinator.settingsStore.settings.readsCallScreen = $0
                        // The system's prompt, the first time; after that
                        // it is granted in System Settings and nowhere else.
                        if $0, !CallScreenReader.isAllowed, !CallScreenReader.requestAccess() {
                            CallScreenReader.openPrivacySettings()
                        }
                    }))
                Text(!settings.readsCallScreen || CallScreenReader.isAllowed
                     ? "While a meeting records, whenever Zoom, a Slack huddle or a call in a "
                        + "browser comes to the front, a picture of its window is read for the "
                        + "names of those invited, and the summary's Participants says who of "
                        + "those who accepted was on the call. The picture is read on this Mac "
                        + "and never kept."
                     : "Needs the Screen Recording permission, in System Settings ▸ Privacy & "
                        + "Security ▸ Screen & System Audio Recording, and Clio opened again "
                        + "after it is granted.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } footer: {
                Text("Each meeting is one Markdown file: your notes, the summary and "
                     + "the transcript. Your side is marked Me; the call is Others.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Write a summary when the meeting ends", isOn: Binding(
                    get: { settings.meetingSummaries },
                    set: { coordinator.settingsStore.settings.meetingSummaries = $0 }))
                    .disabled(!coordinator.canSummarize)
                Text(coordinator.canSummarize
                     ? "Written by \(coordinator.summaryModelName); choose another under Settings ▸ Model."
                     : "Nothing can write one yet: download a summarization model under Settings ▸ Model.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                PromptEditor(
                    coordinator: coordinator, title: "Instructions for the summary",
                    setting: \.summaryPrompt, standard: MeetingSummarizer.finalInstructions,
                    caption: "The transcript, your notes and who was invited are given to the "
                        + "model after this. Used for the next summary, and by Summarize Again.",
                    tool: "1")
                Picker("Font", selection: Binding(
                    get: { settings.summaryFont },
                    set: { coordinator.settingsStore.settings.summaryFont = $0 })) {
                    ForEach(SummaryFont.allCases, id: \.self) { Text($0.label).tag($0) }
                }
            } header: {
                Text("Summaries")
            }

            Section {
                PromptEditor(
                    coordinator: coordinator, title: "Instructions for the chat",
                    setting: \.chatPrompt, standard: MeetingChat.instructions,
                    caption: "Who you are (\(NSFullUserName()), or as the invitation names you), the meeting, its notes, "
                        + "summary and transcript are given to the model after this. "
                        + "Used from the next question.",
                    tool: "chat")
            } header: {
                Text("Chat")
            } footer: {
                Text("The bubble beside search, on a meeting with a transcript: questions "
                     + "about it, answered by the model that writes summaries.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Let other apps on this Mac read your meetings", isOn: Binding(
                    get: { settings.mcpServer },
                    set: {
                        coordinator.settingsStore.settings.mcpServer = $0
                        coordinator.updateMCPServer()
                    }))
                if settings.mcpServer {
                    LabeledContent {
                        Button("Copy") { TextInjector.copy(coordinator.mcpAddress) }
                    } label: {
                        Text(coordinator.mcpAddress)
                            .font(.system(.body, design: .monospaced))
                            .textSelection(.enabled)
                        if let problem = coordinator.mcpProblem {
                            Text(problem).foregroundStyle(.orange)
                        } else {
                            Text("An MCP server: add this address to an app that speaks the Model "
                                 + "Context Protocol — Claude, LM Studio — as a connector.")
                        }
                    }
                }
            } header: {
                Text("Other apps")
            } footer: {
                Text("Off, nothing Clio wrote is read by anything but Clio. On, an app on this "
                     + "Mac that you give the address to can search your meetings and read their "
                     + "notes, summaries and transcripts — and nothing else: it cannot change, "
                     + "delete or record. What that app then does with what it reads, including "
                     + "sending it to a model in the cloud, is that app's doing. Only this Mac "
                     + "can reach the address.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Section("Access") {
                LabeledContent("Calendar") {
                    switch coordinator.calendar.access {
                    case .granted:
                        Text("Allowed").foregroundStyle(.secondary)
                    case .notDetermined:
                        Button("Allow") { Task { await coordinator.calendar.requestAccess() } }
                    case .denied:
                        Button("Open Privacy Settings") { coordinator.calendar.openPrivacySettings() }
                    }
                }
                LabeledContent {
                    HStack(spacing: 8) {
                        // Found out, not assumed: an inaudible tone, and
                        // whether a tap hears it. The same check a meeting
                        // runs when it has heard nothing.
                        Button(isProbing ? "Checking…" : "Check") {
                            isProbing = true
                            Task {
                                probe = await SystemAudioProbe.run()
                                isProbing = false
                            }
                        }
                        .disabled(isProbing)
                        Button("Open Privacy Settings") { MeetingView.openSystemAudioSettings() }
                    }
                } label: {
                    Text("Call audio")
                    switch probe {
                    case .allowed: Text("Allowed: Clio can hear the other side of a call.")
                    case .refused: Text("Refused: allow Clio under System Audio Recording.")
                        .foregroundStyle(.orange)
                    case .inconclusive(let reason): Text("Could not be checked: \(reason)")
                    case nil: EmptyView()
                    }
                }
                Text("The calendar names each meeting and lists who was invited. "
                     + "Call audio is what lets Clio hear the other side; macOS asks "
                     + "the first time a meeting starts.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var folderName: String {
        let url = MeetingMarkdown.folder(customPath: settings.meetingsFolderPath)
        return (url.path as NSString).abbreviatingWithTildeInPath
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.directoryURL = MeetingMarkdown.folder(customPath: settings.meetingsFolderPath)
        if panel.runModal() == .OK, let url = panel.url {
            coordinator.settingsStore.settings.meetingsFolderPath = url.path
            coordinator.meetingsFolderChanged()
        }
    }
}

private struct FeedbackTab: View {
    @Bindable var coordinator: AppCoordinator

    var body: some View {
        Form {
            Section {
                Picker("Overlay", selection: Binding(
                    get: { coordinator.settingsStore.settings.overlayPosition },
                    set: {
                        coordinator.settingsStore.settings.overlayPosition = $0
                        // Show it where it will actually sit. A corner is hard
                        // to picture from a radio button, and the pill is only
                        // ever on screen while dictating.
                        coordinator.previewOverlayPosition($0)
                    })) {
                    ForEach(OverlayPosition.allCases, id: \.self) { position in
                        Text(position.label).tag(position)
                    }
                }
                .pickerStyle(.radioGroup)

                Picker("Size", selection: Binding(
                    get: { coordinator.settingsStore.settings.pillSize },
                    set: {
                        coordinator.settingsStore.settings.pillSize = $0
                        coordinator.applySettings()
                        // Shown at the new size where it will sit, for the
                        // same reason the position is: "1.25×" is a number,
                        // and the pill is only otherwise seen while dictating.
                        coordinator.previewOverlayPosition(
                            coordinator.settingsStore.settings.overlayPosition)
                    })) {
                    ForEach(PillSize.allCases, id: \.self) { size in
                        Text(size.label).tag(size)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section {
                Toggle("Play sound when recording starts", isOn: Binding(
                    get: { coordinator.settingsStore.settings.playSoundOnStart },
                    set: { coordinator.settingsStore.settings.playSoundOnStart = $0 }))
                Toggle("Play sound when recording stops", isOn: Binding(
                    get: { coordinator.settingsStore.settings.playSoundOnStop },
                    set: { coordinator.settingsStore.settings.playSoundOnStop = $0 }))
                Toggle("Play sound when cancelled", isOn: Binding(
                    get: { coordinator.settingsStore.settings.playSoundOnCancel },
                    set: { coordinator.settingsStore.settings.playSoundOnCancel = $0 }))
            }

            Section {
                Toggle("Keep history after quitting", isOn: Binding(
                    get: { coordinator.settingsStore.settings.keepHistoryOnDisk },
                    set: {
                        coordinator.settingsStore.settings.keepHistoryOnDisk = $0
                        coordinator.applySettings()
                    }))

                LabeledContent("Stored") {
                    Text("\(coordinator.history.entries.count) of "
                         + "\(HistoryStore.limit)")
                        .foregroundStyle(.secondary)
                }

                Button("Clear History") { coordinator.history.clear() }
                    .disabled(coordinator.history.entries.isEmpty)
            } header: {
                Text("History")
            } footer: {
                Text("The last \(HistoryStore.limit) transcripts are kept in "
                     + "memory so you can re-copy them. Writing them to disk is "
                     + "off by default — dictated text is whatever you said.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - About

private struct AboutTab: View {
    @Bindable var coordinator: AppCoordinator

    var body: some View {
        Form {
            Section {
                HStack {
                    Spacer()
                    VStack(spacing: 8) {
                        AppIcon.image
                            .resizable()
                            .frame(width: 96, height: 96)
                        Text("Clio")
                            .font(.title2.weight(.semibold))
                        Text("Native macOS dictation, entirely on this Mac.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(.vertical, 8)
                .listRowInsets(EdgeInsets())
            }

            Section {
                LabeledContent("Version", value: Self.version)
                LabeledContent("Source") {
                    Link("github.com/petit-software/clio",
                         destination: URL(string: "https://github.com/petit-software/clio")!)
                }
                LabeledContent("Shortcut listener",
                               value: coordinator.isHotkeyRunning ? "Running" : "Stopped")
            }

            if let updates = coordinator.updates {
                Section {
                    Toggle("Check for updates automatically", isOn: Binding(
                        get: { updates.automaticallyChecks },
                        set: { updates.automaticallyChecks = $0 }))

                    LabeledContent("Last checked") {
                        Text(updates.lastCheckDate.map {
                            $0.formatted(date: .abbreviated, time: .shortened)
                        } ?? "Never")
                            .foregroundStyle(.secondary)
                    }

                    Button("Check Now") { updates.checkForUpdates() }
                        .disabled(!updates.canCheck)
                } header: {
                    Text("Updates")
                } footer: {
                    Text("Clio is distributed outside the App Store, so this "
                         + "is how fixes reach you. Updates are downloaded only "
                         + "after you agree to them.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            if let error = coordinator.settingsStore.lastSaveError {
                Section {
                    Label("Settings could not be saved: \(error)",
                          systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }

        }
        .formStyle(.grouped)
    }

    private static var version: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        return "\(short ?? "0.1") (\(build ?? "1"))"
    }
}

/// Everything that pops up, on request: the onboarding card, the dictation
/// pill in each of its endings, and the three meeting cards. Each is the
/// real one, with nothing behind it — no call, no calendar, no microphone
/// — so its look and its timing can be judged without arranging for the
/// thing that causes it. Only in builds that are not releases.
private struct DeveloperSection: View {
    let coordinator: AppCoordinator

    var body: some View {
        Section {
            LabeledContent("Onboarding") {
                HStack(spacing: 8) {
                    Button("Welcome") { coordinator.showIntro?(.welcome) }
                    Button("Setup") { coordinator.showIntro?(.setup) }
                }
            }
            LabeledContent("Dictation pill") {
                HStack(spacing: 8) {
                    Button("Dictation") { coordinator.previewDictation() }
                    Button("Nothing Heard") { coordinator.previewNothingHeard() }
                    Button("Error") { coordinator.previewDictationError() }
                }
            }
            LabeledContent("Meeting cards") {
                HStack(spacing: 8) {
                    Button("Call Detected") { coordinator.previewOffer(.call) }
                    Button("Call Starting") { coordinator.previewOffer(.calendar) }
                    Button("Call Ended") { coordinator.previewOffer(.countdown) }
                }
            }
            // Not a popup: what a call's window says for a minute, to a
            // file — how the names read from a call are checked.
            LabeledContent("Call window") {
                HStack(spacing: 8) {
                    Button("Zoom") { coordinator.dumpCallWindow(.zoom) }
                    Button("Google Meet") { coordinator.dumpCallWindow(.meet) }
                    Button("Slack") { coordinator.dumpCallWindow(.slack) }
                }
            }
            // Not a popup either: where the last dictations' time went.
            if !coordinator.dictationTimings.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Dictation timing")
                    ForEach(Array(coordinator.dictationTimings.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            }
            if let status = coordinator.callDumpStatus {
                Text(status)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        } header: {
            Text("Previews")
        } footer: {
            Text("Call window reads a call that is on for a minute and shows the file it "
                 + "wrote: who its window said was there and speaking. "
                 + "The rest shows each popup as it really appears, with nothing behind it: no call, "
                 + "nothing recorded, and buttons that only close it. The onboarding card is "
                 + "the real one — its buttons do ask for permissions. This pane is in "
                 + "builds made with build-app.sh and not in releases.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .controlSize(.small)
    }
}

/// Shown in General and About, so a missing permission is visible wherever the
/// user happens to look — §7 asks for persistent but non-nagging.
struct PermissionBanner: View {
    @Bindable var coordinator: AppCoordinator

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            row(title: "Microphone",
                state: coordinator.permissions.microphone,
                action: { Task { await coordinator.permissions.requestMicrophone() } },
                settingsAction: coordinator.permissions.openMicrophoneSettings)

            row(title: "Accessibility",
                state: coordinator.permissions.accessibility,
                action: coordinator.permissions.requestAccessibility,
                settingsAction: coordinator.permissions.openAccessibilitySettings)
        }
    }

    @ViewBuilder
    private func row(title: String,
                     state: PermissionState,
                     action: @escaping () -> Void,
                     settingsAction: @escaping () -> Void) -> some View {
        HStack {
            Image(systemName: state.isGranted ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(state.isGranted ? .green : .secondary)
            Text(title)
            Spacer()
            if !state.isGranted {
                Button(state == .notDetermined ? "Grant…" : "Open Settings…") {
                    state == .notDetermined ? action() : settingsAction()
                }
                .controlSize(.small)
            }
        }
    }
}

// MARK: - Previews

#if DEBUG
/// A configured install: permissions granted, a model on disk, two mics.
#Preview("Settings — configured") {
    SettingsView(coordinator: Preview.coordinator(
        transcripts: Preview.sampleTranscripts,
        settings: { $0.activeModelID = Preview.installedModel.id }))
}

/// A fresh install: nothing granted, nothing downloaded, one model mid-flight.
/// This is the state a new user actually sees, and the one easiest to forget.
#Preview("Settings — fresh install") {
    SettingsView(coordinator: Preview.freshCoordinator)
}

#Preview("Audio — Bluetooth warning") {
    SettingsView(coordinator: Preview.coordinator(
        devices: [Preview.builtInMic, Preview.headset],
        settings: { $0.inputDeviceUID = Preview.headset.id }))
}

/// The microphone the user chose is not plugged in.
#Preview("Audio — device unplugged") {
    SettingsView(coordinator: Preview.coordinator(
        devices: [Preview.builtInMic],
        settings: { $0.inputDeviceUID = "a-headset-that-is-not-here" }))
}

#Preview("Permission banner") {
    Form {
        Section("Nothing granted") {
            PermissionBanner(coordinator: Preview.coordinator(
                microphone: .notDetermined, accessibility: .notDetermined))
        }
        Section("Microphone only") {
            PermissionBanner(coordinator: Preview.coordinator(
                microphone: .granted, accessibility: .notDetermined))
        }
        Section("Denied — must go to System Settings") {
            PermissionBanner(coordinator: Preview.coordinator(
                microphone: .denied, accessibility: .denied))
        }
        Section("All granted") {
            PermissionBanner(coordinator: Preview.coordinator())
        }
    }
    .formStyle(.grouped)
    .frame(width: 460)
}
#endif
