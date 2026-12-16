import Foundation
import Testing
@testable import UsageCore

@Suite("CLIProxy Gemini active quota")
struct CliproxyGeminiQuotaTests {
    private static let t0 = date("2026-12-16T18:00:00Z")
    private static let config = SourceConfig(url: URL(string: "http://cliproxy.test:8317")!, secret: "mgmt-key")

    // MARK: Parser

    @Test func parsesGeminiBucketsAndIgnoresThirdPartyGroup() throws {
        let body = Data("""
            {
              "groups": [
                {
                  "displayName": "Gemini Models",
                  "description": "Models within this group: Gemini Flash, Gemini Pro",
                  "buckets": [
                    {
                      "bucketId": "gemini-weekly",
                      "displayName": "Weekly Limit Remaining",
                      "window": "weekly",
                      "resetTime": "2026-12-20T02:43:12Z",
                      "remainingFraction": 0.25
                    },
                    {
                      "bucketId": "gemini-5h",
                      "displayName": "Five Hour Limit Remaining",
                      "window": "5h",
                      "resetTime": "2026-12-16T21:15:00Z",
                      "remainingFraction": 0.72
                    }
                  ]
                },
                {
                  "displayName": "Claude and GPT models",
                  "buckets": [
                    {
                      "bucketId": "3p-weekly",
                      "window": "weekly",
                      "resetTime": "2026-12-21T00:00:00Z",
                      "remainingFraction": 0.1
                    },
                    {
                      "bucketId": "3p-5h",
                      "window": "5h",
                      "resetTime": "2026-12-16T20:00:00Z",
                      "remainingFraction": 0.05
                    }
                  ]
                }
              ]
            }
            """.utf8)

        let parsed = try CliproxyGeminiQuotaParser.parse(body, fileKey: "antigravity-a@example.com.json",
                                                         observedAt: Self.t0).get()
        #expect(parsed.hasGroups)
        #expect(parsed.readings.count == 2)
        let fiveHour = parsed.readings[0]
        #expect(fiveHour.provider == .gemini)
        #expect(fiveHour.window == .fiveHour)
        #expect(abs(fiveHour.usedPercent - 28) < 1e-6)
        #expect(fiveHour.resetsAt == date("2026-12-16T21:15:00Z"))
        #expect(fiveHour.source == .active)

        let weekly = parsed.readings[1]
        #expect(weekly.provider == .gemini)
        #expect(weekly.window == .weekly)
        #expect(abs(weekly.usedPercent - 75) < 1e-6)
        #expect(weekly.resetsAt == date("2026-12-20T02:43:12Z"))
        #expect(weekly.source == .active)
    }

    @Test func parsesSnakeCasePercentStringsAndPicksMostConstrainingBucket() throws {
        let body = Data("""
            {
              "groups": [
                {
                  "display_name": "Gemini Pro",
                  "buckets": [
                    {"bucket_id": "gemini-pro-5h", "remaining_fraction": "80%", "reset_time": "2026-12-16T22:00:00Z"}
                  ]
                },
                {
                  "display_name": "Gemini Flash",
                  "buckets": [
                    {"bucket_id": "gemini-flash-5h", "remaining_fraction": 0.4, "reset_time": "2026-12-16T23:00:00Z"}
                  ]
                }
              ]
            }
            """.utf8)

        let parsed = try CliproxyGeminiQuotaParser.parse(body, fileKey: "antigravity-a@example.com.json",
                                                         observedAt: Self.t0).get()
        #expect(parsed.readings.count == 1)
        #expect(parsed.readings[0].window == .fiveHour)
        #expect(abs(parsed.readings[0].usedPercent - 60) < 1e-6)
        #expect(parsed.readings[0].resetsAt == date("2026-12-16T23:00:00Z"))
    }

    // MARK: api-call source

    @Test func sendsExactApiCallPayloadAndFallsBackOnUpstreamError() async throws {
        let transport = ApiCallTransport { request, attempt in
            if attempt == 1 {
                return Self.apiCallEnvelope(statusCode: 503, body: #"{"error":"unavailable"}"#)
            }
            return Self.apiCallEnvelope(statusCode: 200, body: Self.summaryJSON(fiveHourLeft: 0.6, weeklyLeft: 0.8))
        }
        let source = CliproxyGeminiQuotaSource(config: Self.config, transport: transport,
                                               now: FixedNowProvider(Self.t0))
        let target = GeminiTarget(fileKey: "antigravity-a@example.com.json",
                                  authIndex: "abc123", projectID: "aicode-consumers")

        let readings = try await source.fetch(target: target).get()
        #expect(readings.count == 2)
        #expect(abs(readings[0].usedPercent - 40) < 1e-6)
        #expect(abs(readings[1].usedPercent - 20) < 1e-6)

        let requests = transport.requests
        #expect(requests.count == 2)
        #expect(requests[0].httpMethod == "POST")
        #expect(requests[0].url?.path == "/v8/management/requests/api-call")
        #expect(requests[0].value(forHTTPHeaderField: "Authorization") == "Bearer mgmt-key")

        let firstJSON = try CliproxyJSON.parse(try #require(requests[0].httpBody))
        #expect(firstJSON["auth_index"]?.string == "abc123")
        #expect(firstJSON["method"]?.string == "POST")
        #expect(firstJSON["url"]?.string == "https://daily-cloudcode-pa.googleapis.com/v1internal:retrieveUserQuotaSummary")
        #expect(firstJSON["header"]?["Authorization"]?.string == "Bearer $TOKEN$")
        #expect(firstJSON["header"]?["User-Agent"]?.string == CliproxyGeminiQuotaSource.userAgent)
        #expect(firstJSON["data"]?.string == #"{"project":"aicode-consumers"}"#)

        let secondJSON = try CliproxyJSON.parse(try #require(requests[1].httpBody))
        #expect(secondJSON["url"]?.string == "https://daily-cloudcode-pa.sandbox.googleapis.com/v1internal:retrieveUserQuotaSummary")
    }

    @Test func upstream401DoesNotReturnAuthErrorWhileManagement401Does() async throws {
        let upstream401 = ApiCallTransport { _, _ in
            Self.apiCallEnvelope(statusCode: 401, body: #"{"error":"token expired"}"#)
        }
        let s1 = CliproxyGeminiQuotaSource(config: Self.config, transport: upstream401,
                                           now: FixedNowProvider(Self.t0))
        let target = GeminiTarget(fileKey: "antigravity-a@example.com.json",
                                  authIndex: "abc123", projectID: "proj")
        let r1 = await s1.fetch(target: target)
        #expect(r1 == .failure(.http(401)))
        if case .failure(let e) = r1 { #expect(!e.isAuthError) }

        let mgmt401 = ApiCallTransport { _, _ in (401, Data(#"{"error":"unauthorized"}"#.utf8)) }
        let s2 = CliproxyGeminiQuotaSource(config: Self.config, transport: mgmt401,
                                           now: FixedNowProvider(Self.t0))
        let r2 = await s2.fetch(target: target)
        #expect(r2 == .failure(.unauthorized))
        #expect(mgmt401.requests.count == 1)
    }

    // MARK: Hourly coordinator polling, pooling, refresh, backoff & staleness

    @Test func poolsTwoAntigravityAccountsAndPollsHourlyWithManualRefreshAndResetTrigger() async throws {
        let clock = T8Clock(Self.t0)
        let store = try SQLiteHistoryStore(path: ":memory:", now: clock)
        let settings = PoolSettings()
        let ledger = Ledger(store: store, settings: settings)

        let transport = DualAccountTransport(clock: clock)
        let setup = PollSetup(
            savedConfig: { _ in Self.config },
            makeSource: { _, config in CliproxySource(config: config, transport: transport, now: clock) },
            makeForkSource: { _ in nil },
            makeGeminiSource: { config in CliproxyGeminiQuotaSource(config: config, transport: transport, now: clock) }
        )
        let coordinator = PollCoordinator(setup: setup, ledger: ledger, store: store,
                                          settings: settings, clock: clock)

        // Tick 1 (t = 0): polls both Antigravity accounts and pools them (80% & 40% -> 60% 5h; 90% & 50% -> 70% weekly).
        await coordinator.tick()
        #expect(transport.apiCallCount == 2)
        let m1 = try #require(await coordinator.model)
        let gemini1 = try #require(m1.row(.gemini))
        #expect(gemini1.fiveHour?.known == 2 && gemini1.fiveHour?.total == 2)
        #expect(gemini1.fiveHour?.usable == PercentRange(exact: 60))
        #expect(gemini1.weekly?.quota == PercentRange(exact: 70))
        #expect(gemini1.fiveHour?.accounts.map(\.email) == ["one@example.com", "two@example.com"])
        #expect(gemini1.fiveHour?.accounts.allSatisfy { !$0.stale } == true)

        // Tick 2 (t = +55m): within 1h interval -> zero new api-calls, still fresh (not stale!).
        clock.advance(55 * 60)
        await coordinator.tick()
        #expect(transport.apiCallCount == 2)
        let m2 = try #require(await coordinator.model)
        #expect(m2.row(.gemini)?.fiveHour?.accounts.allSatisfy { !$0.stale } == true)

        // Tick 3 (t = +60m): hour elapsed -> polls both accounts again with updated values.
        transport.fiveHourLeft = ["idx-1": 0.5, "idx-2": 0.5]
        clock.advance(5 * 60)
        await coordinator.tick()
        #expect(transport.apiCallCount == 4)
        let m3 = try #require(await coordinator.model)
        #expect(m3.row(.gemini)?.fiveHour?.usable == PercentRange(exact: 50))

        // Manual refresh at +10m bypasses the 1-hour throttle immediately.
        transport.fiveHourLeft = ["idx-1": 0.9, "idx-2": 0.7]
        clock.advance(10 * 60)
        await coordinator.refresh()
        #expect(transport.apiCallCount == 6)
        let m4 = try #require(await coordinator.model)
        #expect(m4.row(.gemini)?.fiveHour?.usable == PercentRange(exact: 80))

        // Account 1 reset passes at t0 + 2h (20:00Z): triggers a poll for account 1 only between hourly ticks.
        clock.set(date("2026-12-16T20:01:00Z"))
        transport.fiveHourLeft = ["idx-1": 1.0, "idx-2": 0.7]
        await coordinator.tick()
        #expect(transport.apiCallCount == 7)
        let m5 = try #require(await coordinator.model)
        #expect(m5.row(.gemini)?.fiveHour?.usable == PercentRange(exact: 85))
    }

    @Test func transientFailureBacksOffFiveMinutesAndMarksStaleAfterNinetyMinutes() async throws {
        let clock = T8Clock(Self.t0)
        let store = try SQLiteHistoryStore(path: ":memory:", now: clock)
        let settings = PoolSettings()
        let ledger = Ledger(store: store, settings: settings)

        let transport = DualAccountTransport(clock: clock)
        let setup = PollSetup(
            savedConfig: { _ in Self.config },
            makeSource: { _, config in CliproxySource(config: config, transport: transport, now: clock) },
            makeForkSource: { _ in nil },
            makeGeminiSource: { config in CliproxyGeminiQuotaSource(config: config, transport: transport, now: clock) }
        )
        let coordinator = PollCoordinator(setup: setup, ledger: ledger, store: store,
                                          settings: settings, clock: clock)

        // Initial success at t0.
        await coordinator.tick()
        #expect(transport.apiCallCount == 2)

        // At +60m, account 2 fails upstream (502 across all 3 fallback URLs), account 1 succeeds.
        transport.failingAuthIndices = ["idx-2"]
        clock.advance(3600)
        await coordinator.tick()
        // 1 call for idx-1 + 3 fallback calls for idx-2 = 4 more calls (total 6).
        #expect(transport.apiCallCount == 6)
        let mFail = try #require(await coordinator.model)
        // Cliproxy is NOT latched and account 2 keeps its earlier reading.
        #expect(mFail.sources[.cliproxy] == .ok(at: clock.now))
        #expect(mFail.row(.gemini)?.fiveHour?.known == 2)

        // At +62m (< 5m backoff): no retry yet.
        clock.advance(120)
        await coordinator.tick()
        #expect(transport.apiCallCount == 6)

        // At +65m (5m backoff elapsed): retries only idx-2 and recovers.
        transport.failingAuthIndices = []
        clock.advance(180)
        await coordinator.tick()
        #expect(transport.apiCallCount == 7)

        // Advance 91 minutes with failing polls so reading age exceeds 90m stale threshold.
        transport.failingAuthIndices = ["idx-1", "idx-2"]
        clock.advance(91 * 60)
        await coordinator.tick()
        let mStale = try #require(await coordinator.model)
        #expect(mStale.row(.gemini)?.fiveHour?.accounts.allSatisfy(\.stale) == true)
    }

    @Test func relaunchReusesRecentStoredGeminiReadingsWithoutRepolling() async throws {
        let clock = T8Clock(Self.t0)
        let dbPath = FileManager.default.temporaryDirectory
            .appendingPathComponent("gemini-relaunch-\(UUID().uuidString).sqlite").path
        defer { try? FileManager.default.removeItem(atPath: dbPath) }

        let transport = DualAccountTransport(clock: clock)
        func makeCoordinator() throws -> PollCoordinator {
            let store = try SQLiteHistoryStore(path: dbPath, now: clock)
            let settings = PoolSettings()
            let ledger = Ledger(store: store, settings: settings)
            let setup = PollSetup(
                savedConfig: { _ in Self.config },
                makeSource: { _, config in CliproxySource(config: config, transport: transport, now: clock) },
                makeForkSource: { _ in nil },
                makeGeminiSource: { config in CliproxyGeminiQuotaSource(config: config, transport: transport, now: clock) }
            )
            return PollCoordinator(setup: setup, ledger: ledger, store: store, settings: settings, clock: clock)
        }

        let first = try makeCoordinator()
        await first.tick()
        #expect(transport.apiCallCount == 2)

        // Simulate relaunch 20 minutes later: should restore Gemini readings and skip api-call.
        clock.advance(20 * 60)
        let second = try makeCoordinator()
        await second.tick()
        #expect(transport.apiCallCount == 2)
        let model = try #require(await second.model)
        #expect(model.row(.gemini)?.fiveHour?.usable == PercentRange(exact: 60))
    }

    // MARK: Helpers

    private static func summaryJSON(fiveHourLeft: Double, weeklyLeft: Double,
                                    fiveHourReset: String = "2026-12-16T22:00:00Z",
                                    weeklyReset: String = "2026-12-20T00:00:00Z") -> String {
        """
        {
          "groups": [
            {
              "displayName": "Gemini Models",
              "buckets": [
                {"bucketId": "gemini-5h", "window": "5h", "remainingFraction": \(fiveHourLeft), "resetTime": "\(fiveHourReset)"},
                {"bucketId": "gemini-weekly", "window": "weekly", "remainingFraction": \(weeklyLeft), "resetTime": "\(weeklyReset)"}
              ]
            },
            {
              "displayName": "Claude and GPT models",
              "buckets": [
                {"bucketId": "3p-5h", "window": "5h", "remainingFraction": 0.0, "resetTime": "\(fiveHourReset)"}
              ]
            }
          ]
        }
        """
    }

    private static func apiCallEnvelope(statusCode: Int, body: String) -> (Int, Data) {
        let obj: [String: Any] = ["status_code": statusCode, "body": body]
        let data = try! JSONSerialization.data(withJSONObject: obj)
        return (200, data)
    }

    private final class ApiCallTransport: HTTPTransport, @unchecked Sendable {
        private let lock = NSLock()
        private var recorded: [URLRequest] = []
        private let handler: @Sendable (URLRequest, Int) -> (Int, Data)

        init(handler: @escaping @Sendable (URLRequest, Int) -> (Int, Data)) {
            self.handler = handler
        }

        var requests: [URLRequest] { lock.withLock { recorded } }

        func send(_ r: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let attempt = lock.withLock { () -> Int in
                recorded.append(r)
                return recorded.count
            }
            let (status, body) = handler(r, attempt)
            let response = HTTPURLResponse(url: r.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                           headerFields: ["Content-Type": "application/json"])!
            return (body, response)
        }
    }

    private final class DualAccountTransport: HTTPTransport, @unchecked Sendable {
        private let lock = NSLock()
        private let clock: T8Clock
        private var _apiCallCount = 0
        private var _fiveHourLeft: [String: Double] = ["idx-1": 0.8, "idx-2": 0.4]
        private var _weeklyLeft: [String: Double] = ["idx-1": 0.9, "idx-2": 0.5]
        private var _failingAuthIndices: Set<String> = []

        init(clock: T8Clock) { self.clock = clock }

        var apiCallCount: Int { lock.withLock { _apiCallCount } }
        var fiveHourLeft: [String: Double] {
            get { lock.withLock { _fiveHourLeft } }
            set { lock.withLock { _fiveHourLeft = newValue } }
        }
        var failingAuthIndices: Set<String> {
            get { lock.withLock { _failingAuthIndices } }
            set { lock.withLock { _failingAuthIndices = newValue } }
        }

        func send(_ r: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let path = r.url?.path ?? ""
            let (status, body): (Int, Data)
            switch path {
            case "/v8/management/credentials":
                (status, body) = (200, Data("""
                    {"files":[
                      {"id":"antigravity-one@example.com.json","name":"antigravity-one@example.com.json",
                       "provider":"antigravity","email":"one@example.com","auth_index":"idx-1",
                       "project_id":"proj-1","disabled":false,"unavailable":false,"success":0,"failed":0},
                      {"id":"antigravity-two@example.com.json","name":"antigravity-two@example.com.json",
                       "provider":"antigravity","email":"two@example.com","auth_index":"idx-2",
                       "project_id":"proj-2","disabled":false,"unavailable":false,"success":0,"failed":0}
                    ]}
                    """.utf8))
            case "/v0/management/routing/strategy":
                (status, body) = (200, Data(#"{"strategy":"round-robin"}"#.utf8))
            case "/v0/management/config":
                (status, body) = (200, Data(#"{"routing":{"session-affinity":false}}"#.utf8))
            case "/v8/management/requests/api-call":
                let json = try CliproxyJSON.parse(r.httpBody ?? Data())
                let authIndex = json["auth_index"]?.string ?? ""
                let (failing, five, week) = lock.withLock { () -> (Bool, Double, Double) in
                    _apiCallCount += 1
                    return (_failingAuthIndices.contains(authIndex),
                            _fiveHourLeft[authIndex] ?? 1.0,
                            _weeklyLeft[authIndex] ?? 1.0)
                }
                if failing {
                    (status, body) = CliproxyGeminiQuotaTests.apiCallEnvelope(statusCode: 502, body: "{}")
                } else {
                    let reset = authIndex == "idx-1" ? "2026-12-16T20:00:00Z" : "2026-12-16T23:00:00Z"
                    let payload = CliproxyGeminiQuotaTests.summaryJSON(fiveHourLeft: five, weeklyLeft: week,
                                                                       fiveHourReset: reset)
                    (status, body) = CliproxyGeminiQuotaTests.apiCallEnvelope(statusCode: 200, body: payload)
                }
            default:
                (status, body) = (404, Data())
            }
            let response = HTTPURLResponse(url: r.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                           headerFields: ["Content-Type": "application/json"])!
            return (body, response)
        }
    }
}
