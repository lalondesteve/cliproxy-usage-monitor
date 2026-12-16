import Foundation

public enum Unavailability: Codable, Equatable, Sendable {
    /// cliproxy `unavailable`
    case upstreamUnavailable
    /// weight <= 0 under weighted-round-robin
    case outOfRotation
    /// A credential with a future retry time.
    case coolingDown(until: Date?)
}

public struct AccountRouting: Codable, Equatable, Sendable {
    public let priority: Int
    public let weight: Int

    public init(priority: Int, weight: Int) {
        self.priority = priority
        self.weight = weight
    }
}

/// One per credential file.
public struct AccountSnapshot: Codable, Equatable, Sendable {
    /// Identity rule from plan.md "Identity", before the alias list.
    public let id: AccountID
    /// Credential file name.
    public let fileKey: String
    public let email: String?
    public let enabled: Bool
    /// Empty = the source calls it available.
    public let unavailable: [Unavailability]
    /// Total requests, successful and failed, when available.
    public let requestCounter: Int?
    public let routing: AccountRouting?

    public init(id: AccountID, fileKey: String, email: String?, enabled: Bool,
                unavailable: [Unavailability], requestCounter: Int?, routing: AccountRouting?) {
        self.id = id
        self.fileKey = fileKey
        self.email = email
        self.enabled = enabled
        self.unavailable = unavailable
        self.requestCounter = requestCounter
        self.routing = routing
    }
}

public struct RoutingConfig: Codable, Equatable, Sendable {
    /// Raw values match cliproxy's `routing.strategy` strings.
    public enum Strategy: String, Codable, CaseIterable, Sendable {
        case roundRobin = "round-robin"
        case weightedRoundRobin = "weighted-round-robin"
        case fillFirst = "fill-first"
    }

    public let strategy: Strategy
    public let sessionAffinity: Bool
    public let forcedAccount: AccountID?

    public init(strategy: Strategy, sessionAffinity: Bool, forcedAccount: AccountID?) {
        self.strategy = strategy
        self.sessionAffinity = sessionAffinity
        self.forcedAccount = forcedAccount
    }
}

/// One source poll. The store persists it (`HistoryStore.saveLastSnapshot`).
public struct SourceSnapshot: Codable, Equatable, Sendable {
    public let source: SourceKind
    public let takenAt: Date
    public let accounts: [AccountSnapshot]
    public let readings: [SourceReading]
    public let unclassified: [UnclassifiedReading]
    public let routing: RoutingConfig?

    public init(source: SourceKind, takenAt: Date, accounts: [AccountSnapshot],
                readings: [SourceReading], unclassified: [UnclassifiedReading],
                routing: RoutingConfig?) {
        self.source = source
        self.takenAt = takenAt
        self.accounts = accounts
        self.readings = readings
        self.unclassified = unclassified
        self.routing = routing
    }
}
