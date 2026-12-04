import Foundation

/// Arc offers 12 hours to 30 days; 90 and 180 days are Cra's (#278).
public enum AutoArchiveThreshold: String, Codable, CaseIterable, Identifiable, Sendable {
    case twelveHours, twentyFourHours, sevenDays, thirtyDays, ninetyDays, oneHundredEightyDays
    public var id: String { rawValue }
    public var seconds: TimeInterval {
        switch self {
        case .twelveHours: return 12 * 3600
        case .twentyFourHours: return 24 * 3600
        case .sevenDays: return 7 * 86400
        case .thirtyDays: return 30 * 86400
        case .ninetyDays: return 90 * 86400
        case .oneHundredEightyDays: return 180 * 86400
        }
    }
    public var label: String {
        switch self {
        case .twelveHours: return "12 hours"
        case .twentyFourHours: return "24 hours"
        case .sevenDays: return "7 days"
        case .thirtyDays: return "30 days"
        case .ninetyDays: return "90 days"
        case .oneHundredEightyDays: return "180 days"
        }
    }

    /// Cra 0.1.36 and older know Arc's four and set the whole settings.json aside as corrupt on
    /// any other value, so a longer one is saved as 30 days with `AppSettings.autoArchiveDays`
    /// beside it, which they ignore. A value from a newer Cra loads as the longest one this Cra
    /// knows: a threshold only ever archives later than asked, never sooner.
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: raw) ?? Self.allCases.last!
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(longerThanArc ? Self.thirtyDays.rawValue : rawValue)
    }

    var longerThanArc: Bool { seconds > Self.thirtyDays.seconds }
    var days: Int { Int(seconds / 86400) }

    /// The shortest threshold that archives no sooner than `days`.
    init(days: Int) {
        self = Self.allCases.first { $0.seconds >= TimeInterval(days) * 86400 } ?? Self.allCases.last!
    }
}

/// One profile's "Archive tabs after" (Settings ▸ Profiles): a timer, or never.
public enum AutoArchiveChoice: Equatable, Hashable, Sendable {
    case after(AutoArchiveThreshold)
    case never

    /// As AppSettings.profileAutoArchive holds it: "never" or the threshold's name.
    public var stored: String {
        switch self {
        case .never: "never"
        case .after(let t): t.rawValue
        }
    }

    /// A name from a newer Cra is the longest timer this one knows: never sooner than asked.
    public init(stored: String) {
        self = stored == "never" ? .never : .after(AutoArchiveThreshold(rawValue: stored) ?? AutoArchiveThreshold.allCases.last!)
    }

    var interval: TimeInterval? {
        if case .after(let threshold) = self { return threshold.seconds }
        return nil
    }
}

/// Which Today tabs the archive clock takes (Arc: ArchiveState+AutoArchive, autoArchiveTimeThreshold),
/// each space by its profile's timer (#693).
public enum AutoArchive {
    public static let defaultThreshold: AutoArchiveThreshold = .twelveHours
    public static let defaultChoice: AutoArchiveChoice = .after(defaultThreshold)
    public static let passInterval: TimeInterval = 30 * 60

    /// An unset profile inherits Default's choice. Overrides keep the same names as Cra's settings.json.
    public static func choice(profileID: UUID?, defaultChoice: AutoArchiveChoice = AutoArchive.defaultChoice,
                              stored: [String: String]) -> AutoArchiveChoice {
        guard let profileID, let setting = stored[profileID.uuidString] else { return defaultChoice }
        return AutoArchiveChoice(stored: setting)
    }

    /// Changing Default keeps the timer of each existing profile that was following it.
    public static func setChoice(_ choice: AutoArchiveChoice, profileID: UUID?, otherProfiles: [UUID],
                                 defaultChoice: inout AutoArchiveChoice, stored: inout [String: String]) {
        if let profileID {
            stored[profileID.uuidString] = choice.stored
            return
        }
        for profile in otherProfiles where stored[profile.uuidString] == nil {
            stored[profile.uuidString] = defaultChoice.stored
        }
        defaultChoice = choice
    }

    public struct Tab: Equatable, Sendable {
        public var id: UUID
        /// When it was last shown, or made if never.
        public var lastActive: Date

        public init(id: UUID, lastActive: Date) {
            self.id = id
            self.lastActive = lastActive
        }

        public init(_ item: SidebarItem) {
            self.init(id: item.id, lastActive: item.tab?.timeLastActiveAt ?? item.createdAt)
        }
    }

    /// The tabs idle longer than `choice`'s timer, in order; a tab selected in a window stays.
    public static func due(_ tabs: [Tab], selected: Set<UUID>, choice: AutoArchiveChoice, now: Date) -> [UUID] {
        guard let delay = choice.interval else { return [] }
        return due(tabs, selected: selected, after: delay, now: now)
    }

    static func due(_ tabs: [Tab], selected: Set<UUID>, after delay: TimeInterval, now: Date) -> [UUID] {
        guard delay > 0 else { return [] }
        let cutoff = now.addingTimeInterval(-delay)
        return tabs.filter { !selected.contains($0.id) && $0.lastActive < cutoff }.map(\.id)
    }
}

/// Arc's toast after an archive pass, "Auto archived %d tabs" (Toasts, "Toast indicating that tabs were
/// archived"). A pass mostly runs while nobody is looking, overnight or at the launch an automatic update
/// makes, and the sidebar is just emptier in the morning (X, 25 Nov 2026). So the count waits for someone at
/// Cra to read it, adding up over passes, and is said once.
public struct AutoArchiveNotice: Equatable, Sendable {
    /// Tabs archived since the toast last showed.
    public private(set) var pending: Int

    public init(pending: Int = 0) {
        self.pending = max(0, pending)
    }

    /// Input this recent, with Cra the active app, means someone is at it.
    public static let presenceWindow: TimeInterval = 60

    public static func userPresent(appActive: Bool, idleSeconds: TimeInterval) -> Bool {
        appActive && idleSeconds < presenceWindow
    }

    /// Arc's words; one tab is "1 tab", where Arc's single format says "1 tabs".
    public static func text(count: Int) -> String {
        count == 1 ? "Auto archived 1 tab" : "Auto archived \(count) tabs"
    }

    public mutating func archived(_ count: Int) {
        pending += max(0, count)
    }

    /// The toast's words when someone is there and tabs wait, which clears the count; otherwise nil and
    /// the count keeps waiting.
    public mutating func take(userPresent: Bool) -> String? {
        guard userPresent, pending > 0 else { return nil }
        defer { pending = 0 }
        return Self.text(count: pending)
    }
}
