import ClioCore
import Foundation

/// What the user has said about the day's calendar events: the same
/// meeting on two calendars shown once or apart, and events hidden from
/// the day. Kept in `Settings`; `DayAgenda` does the arranging.
extension AppCoordinator {
    public var eventOptions: DayAgenda.EventOptions {
        let settings = settingsStore.settings
        var hidden = Set(settings.hiddenEvents)
        #if DEBUG
        hidden.formUnion(libraryHiddenOverride)
        #endif
        return DayAgenda.EventOptions(merges: settings.mergesSameEvents,
                                      unmerged: Set(settings.unmergedEvents),
                                      hidden: hidden)
    }

    /// The row's copies go back to a row each, on every day they meet.
    public func unmerge(_ item: DayAgenda.Event) {
        let key = DayAgenda.mergeKey(item.event)
        guard !settingsStore.settings.unmergedEvents.contains(key) else { return }
        settingsStore.settings.unmergedEvents.append(key)
        showToast(symbol: "square.split.2x1.fill", "“\(item.event.title)” unmerged", undo: { [weak self] in
            self?.settingsStore.settings.unmergedEvents.removeAll { $0 == key }
        })
    }

    /// Events taken apart by hand are one row again.
    public func merge(_ item: DayAgenda.Event) {
        let key = DayAgenda.mergeKey(item.event)
        settingsStore.settings.unmergedEvents.removeAll { $0 == key }
    }

    /// Out of the Calendar section and under Hidden — every copy of it,
    /// and every time it comes round.
    public func hide(_ item: DayAgenda.Event) {
        let keys = item.all.map(DayAgenda.hideKey)
        let added = keys.filter { !settingsStore.settings.hiddenEvents.contains($0) }
        guard !added.isEmpty else { return }
        settingsStore.settings.hiddenEvents += Array(Set(added))
        showToast(symbol: "eye.slash.circle.fill", "“\(item.event.title)” hidden", undo: { [weak self] in
            self?.settingsStore.settings.hiddenEvents.removeAll { added.contains($0) }
        })
    }

    public func unhide(_ item: DayAgenda.Event) {
        let keys = Set(item.all.map(DayAgenda.hideKey))
        settingsStore.settings.hiddenEvents.removeAll { keys.contains($0) }
    }
}
