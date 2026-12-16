import Foundation

/// Fetches Gemini quota for one Antigravity credential through cliproxy's
/// `POST /v8/management/requests/api-call` management route.
///
/// CLIProxy refreshes Antigravity OAuth tokens in the background and also refreshes
/// expired tokens on demand inside `api-call`, so this source never handles Google
/// tokens or OAuth client secrets itself.
public struct CliproxyGeminiQuotaSource: GeminiQuotaSource {
    /// Normal cadence between active Gemini polls per account (1 hour).
    public static let pollInterval: TimeInterval = 3600
    /// Backoff after a transient non-auth failure (5 minutes).
    public static let retryInterval: TimeInterval = 300

    static let userAgent = "antigravity/hub/2.23.0 darwin/arm64"
    static let quotaURLs = [
        "https://daily-cloudcode-pa.googleapis.com/v1internal:retrieveUserQuotaSummary",
        "https://daily-cloudcode-pa.sandbox.googleapis.com/v1internal:retrieveUserQuotaSummary",
        "https://cloudcode-pa.googleapis.com/v1internal:retrieveUserQuotaSummary",
    ]

    private let client: CliproxyClient
    private let clock: any NowProvider

    public init(config: SourceConfig, transport: any HTTPTransport, now: any NowProvider) {
        self.client = CliproxyClient(config: config, transport: transport)
        self.clock = now
    }

    public func fetch(target: GeminiTarget) async -> Result<[SourceReading], SourceError> {
        guard let upstreamBody = Self.projectBody(target.projectID) else {
            return .failure(.decoding("project body encoding failed"))
        }

        var lastError: SourceError = .decoding("retrieveUserQuotaSummary returned no groups")
        for upstreamURL in Self.quotaURLs {
            guard let requestBody = Self.apiCallBody(authIndex: target.authIndex,
                                                     url: upstreamURL,
                                                     data: upstreamBody) else {
                return .failure(.decoding("api-call request encoding failed"))
            }

            let data: Data
            switch await client.post(CliproxyClient.apiCallPath, body: requestBody) {
            case .failure(let error):
                // Management-layer failure (including 401/403 auth errors): stop immediately.
                return .failure(error)
            case .success(let payload):
                data = payload
            }

            let observedAt = clock.now
            guard let envelope = try? JSONDecoder().decode(APICallResponse.self, from: data) else {
                return .failure(.decoding("api-call response is not valid JSON"))
            }
            guard (200..<300).contains(envelope.status_code) else {
                // Upstream HTTP error (even 401 from Google) must NOT latch cliproxy management auth.
                lastError = .http(envelope.status_code)
                continue
            }
            let bodyData = Data((envelope.body ?? "").utf8)
            switch CliproxyGeminiQuotaParser.parse(bodyData, fileKey: target.fileKey, observedAt: observedAt) {
            case .success(let parsed) where parsed.hasGroups:
                return .success(parsed.readings)
            case .success:
                lastError = .decoding("retrieveUserQuotaSummary returned no groups")
            case .failure(let error):
                lastError = error
            }
        }
        return .failure(lastError)
    }

    private static func projectBody(_ projectID: String) -> String? {
        guard let data = try? JSONEncoder().encode(ProjectPayload(project: projectID)) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func apiCallBody(authIndex: String, url: String, data: String) -> Data? {
        let payload = APICallRequest(
            auth_index: authIndex,
            method: "POST",
            url: url,
            header: [
                "Authorization": "Bearer $TOKEN$",
                "Content-Type": "application/json",
                "User-Agent": userAgent,
            ],
            data: data
        )
        return try? JSONEncoder().encode(payload)
    }

    private struct ProjectPayload: Encodable {
        let project: String
    }

    private struct APICallRequest: Encodable {
        let auth_index: String
        let method: String
        let url: String
        let header: [String: String]
        let data: String
    }

    private struct APICallResponse: Decodable {
        let status_code: Int
        let body: String?
    }
}

/// Parses the JSON body returned by Google's `v1internal:retrieveUserQuotaSummary`
/// and extracts only Gemini 5-hour and weekly buckets.
enum CliproxyGeminiQuotaParser {
    struct Parsed: Equatable {
        let hasGroups: Bool
        let readings: [SourceReading]
    }

    static func parse(_ data: Data, fileKey: String, observedAt: Date) -> Result<Parsed, SourceError> {
        guard let root = try? CliproxyJSON.parse(data), root.object != nil else {
            return .failure(.decoding("retrieveUserQuotaSummary is not a JSON object"))
        }
        guard let groups = root["groups"]?.array else {
            return .success(Parsed(hasGroups: false, readings: []))
        }

        var chosen: [WindowKind: SourceReading] = [:]
        for group in groups {
            let groupName = normalizeLabel(group["displayName", "display_name"]?.nonEmptyString)
            let isThirdPartyGroup = groupName.map { $0.contains("claude") || $0.contains("gpt") } ?? false
            let isGeminiGroup = !isThirdPartyGroup && (groupName?.contains("gemini") == true)

            for bucket in group["buckets"]?.array ?? [] {
                let bucketID = bucket["bucketId", "bucket_id"]?.nonEmptyString?.lowercased()
                if bucketID?.hasPrefix("3p-") == true { continue }
                let isGeminiBucket = isGeminiGroup || (bucketID?.hasPrefix("gemini-") == true && !isThirdPartyGroup)
                guard isGeminiBucket else { continue }

                guard let fraction = fraction(bucket["remainingFraction", "remaining_fraction"]),
                      let window = windowKind(bucket: bucket, bucketID: bucketID)
                else { continue }

                let resetsAt = bucket["resetTime", "reset_time"]?.nonEmptyString.flatMap(WireDate.parse)
                let reading = SourceReading(
                    provider: .gemini,
                    fileKey: fileKey,
                    window: window,
                    usedPercent: clampPercent((1 - fraction) * 100),
                    resetsAt: resetsAt,
                    observedAt: observedAt,
                    source: .active
                )
                if let existing = chosen[window] {
                    if isMoreConstraining(reading, than: existing) {
                        chosen[window] = reading
                    }
                } else {
                    chosen[window] = reading
                }
            }
        }

        let ordered = [WindowKind.fiveHour, .weekly].compactMap { chosen[$0] }
        return .success(Parsed(hasGroups: !groups.isEmpty, readings: ordered))
    }

    private static func isMoreConstraining(_ candidate: SourceReading, than existing: SourceReading) -> Bool {
        if candidate.usedPercent != existing.usedPercent {
            return candidate.usedPercent > existing.usedPercent
        }
        return (candidate.resetsAt ?? .distantFuture) < (existing.resetsAt ?? .distantFuture)
    }

    private static func fraction(_ node: CliproxyJSON?) -> Double? {
        guard let node else { return nil }
        if let n = node.double, (0...1).contains(n) { return n }
        if let raw = node.nonEmptyString {
            if raw.hasSuffix("%"), let pct = Double(raw.dropLast().trimmingCharacters(in: .whitespaces)),
               (0...100).contains(pct) {
                return pct / 100
            }
            if let n = Double(raw), (0...1).contains(n) { return n }
        }
        return nil
    }

    private static func windowKind(bucket: CliproxyJSON, bucketID: String?) -> WindowKind? {
        if let rawWindow = normalizeLabel(bucket["window"]?.nonEmptyString) {
            switch rawWindow {
            case "5h", "five-hour", "five_hour", "five hour": return .fiveHour
            case "weekly", "week": return .weekly
            default: break
            }
        }
        if let id = bucketID {
            if id.hasSuffix("-5h") || id.hasSuffix("-five-hour") || id.hasSuffix("-five_hour") {
                return .fiveHour
            }
            if id.hasSuffix("-weekly") || id.hasSuffix("-week") {
                return .weekly
            }
        }
        if var label = normalizeLabel(bucket["displayName", "display_name"]?.nonEmptyString) {
            if label.hasSuffix(" remaining") {
                label = String(label.dropLast(" remaining".count)).trimmingCharacters(in: .whitespaces)
            }
            switch label {
            case "5 hour limit", "5-hour limit", "five hour limit", "five-hour limit":
                return .fiveHour
            case "weekly limit":
                return .weekly
            default:
                return nil
            }
        }
        return nil
    }

    private static func normalizeLabel(_ s: String?) -> String? {
        guard let s else { return nil }
        let collapsed = s.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return collapsed.isEmpty ? nil : collapsed
    }
}
