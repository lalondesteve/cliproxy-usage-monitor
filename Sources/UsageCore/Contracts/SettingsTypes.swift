import Foundation

// Settings: T9c edits, T3 and T9a read. Secrets live in the Keychain, not here.

public enum MenubarStyle: String, Codable, CaseIterable, Sendable {
    case normal, compact
}

public struct PoolSettings: Codable, Equatable, Sendable {
    /// Gemini is polled hourly through cliproxy `api-call`, so its readings stay fresh
    /// across the 60-minute interval and go stale if a poll is missed.
    public static let geminiMinimumStaleAfter: TimeInterval = 5400

    public var staleAfter: TimeInterval = 1800
    /// fileKey -> canonical identity
    public var identityAliases: [String: String] = [:]

    public init(staleAfter: TimeInterval = 1800, identityAliases: [String: String] = [:]) {
        self.staleAfter = staleAfter
        self.identityAliases = identityAliases
    }

    public func staleAfter(for provider: Provider) -> TimeInterval {
        provider == .gemini ? max(staleAfter, Self.geminiMinimumStaleAfter) : staleAfter
    }

    // Missing keys take the defaults, so settings saved by an older build still load.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = PoolSettings()
        staleAfter = try c.decodeIfPresent(TimeInterval.self, forKey: .staleAfter) ?? d.staleAfter
        identityAliases = try c.decodeIfPresent([String: String].self, forKey: .identityAliases)
            ?? d.identityAliases
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    public var cliproxyURL: URL?
    public var menubarStyle: MenubarStyle = .normal
    public var pool = PoolSettings()
    public var activeCallsEnabled = false

    public init(cliproxyURL: URL? = nil, menubarStyle: MenubarStyle = .normal,
                pool: PoolSettings = PoolSettings(), activeCallsEnabled: Bool = false) {
        self.cliproxyURL = cliproxyURL
        self.menubarStyle = menubarStyle
        self.pool = pool
        self.activeCallsEnabled = activeCallsEnabled
    }

    // Missing keys take the defaults, so settings saved by an older build still load.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        cliproxyURL = try c.decodeIfPresent(URL.self, forKey: .cliproxyURL)
        menubarStyle = try c.decodeIfPresent(MenubarStyle.self, forKey: .menubarStyle) ?? d.menubarStyle
        pool = try c.decodeIfPresent(PoolSettings.self, forKey: .pool) ?? d.pool
        activeCallsEnabled = try c.decodeIfPresent(Bool.self, forKey: .activeCallsEnabled)
            ?? d.activeCallsEnabled
    }
}
