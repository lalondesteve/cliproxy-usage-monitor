import Foundation
// `AntigravityUsage` has no public initializer; the source builds it.
@testable import UsageCore
@testable import UsageMonitorApp

/// `DashboardModel`s built by hand from the worked examples in
/// docs/implementation-plan.md (not by a pool engine). The 5-hour values follow the
/// examples exactly; weekly lines, emails and reset times the examples leave open are
/// filled in with plausible values so the PNGs show a whole row.
enum T9bExamples {
    static let utc = TimeZone(identifier: "UTC")!

    /// 2026-11-22 at `hhmm` UTC.
    static func at(_ hhmm: String, day: Int = 22) -> Date {
        let f = ISO8601DateFormatter()
        return f.date(from: "2026-11-\(String(format: "%02d", day))T\(hhmm):00Z")!
    }

    static let now = at("13:20")
    static let clock = DropdownClock(now: now, timeZone: utc)

    static func detail(_ alias: String, _ remaining: Double?, resets: String? = nil,
                       read: String? = "13:18", previous: AccountDetail.Previous? = nil,
                       stale: Bool = false, usable: Bool = true, blocked: String? = nil,
                       resetsDay: Int = 22) -> AccountDetail {
        AccountDetail(alias: alias, email: "\(alias)@example.com", remaining: remaining,
                      previous: previous, resetsAt: resets.map { at($0, day: resetsDay) },
                      observedAt: remaining == nil ? nil : read.map { at($0) },
                      stale: stale, usable: usable, blockedReason: blocked)
    }

    static func bar(_ alias: String, _ color: Int, _ remaining: Double, greyed: Bool = false) -> GaugeBar {
        GaugeBar(alias: alias, colorIndex: color, remaining: remaining, greyed: greyed)
    }

    static func weekly(_ values: [Double], pace: Double?, resetsDay: Int = 26) -> WindowGauge {
        let aliases = ["claude-1", "claude-2", "claude-3"]
        let q = PercentRange(exact: values.reduce(0, +) / Double(values.count))
        return WindowGauge(
            window: .weekly, known: values.count, total: values.count, quota: q, usable: q,
            bars: zip(aliases, values).enumerated().map { bar($1.0, $0, $1.1) }
                .sorted { $0.remaining > $1.remaining },
            nextRefill: nil, allFull: false, pace: pace,
            accounts: zip(aliases, values).map { detail($0, $1, resets: "09:00", resetsDay: resetsDay) })
    }

    static func claude(_ five: WindowGauge, weekly: WindowGauge) -> DashboardModel {
        DashboardModel(
            generatedAt: now,
            rows: [ProviderRow(provider: .claude, fiveHour: five, weekly: weekly, monthly: nil,
                               unclassified: [], forecast: nil)],
            sources: [.cliproxy: .ok(at: at("13:19"))])
    }

    /// E1: remaining 70 and 53, third unknown: quota 41-74% (123/3, 223/3), "2 of 3
    /// known", two bars.
    static let e1Five = WindowGauge(
        window: .fiveHour, known: 2, total: 3,
        quota: PercentRange(lower: 123.0 / 3, upper: 223.0 / 3),
        usable: PercentRange(lower: 123.0 / 3, upper: 223.0 / 3),
        bars: [bar("claude-1", 0, 70), bar("claude-2", 1, 53)],
        nextRefill: .init(at: at("14:40"), poolGain: 30.0 / 3), allFull: false, pace: nil,
        accounts: [detail("claude-1", 70, resets: "14:40"), detail("claude-2", 53, resets: "15:05"),
                   detail("claude-3", nil)])
    static let e1 = claude(e1Five, weekly: weekly([80, 62, 35], pace: 0.6))

    /// E2: A 80 usable, B 50 blocked by weekly, C 35 usable: quota 55%, usable 38%
    /// (115/3), B greyed, both numbers shown.
    static let e2Five = WindowGauge(
        window: .fiveHour, known: 3, total: 3,
        quota: PercentRange(exact: 165.0 / 3), usable: PercentRange(exact: 115.0 / 3),
        bars: [bar("claude-1", 0, 80), bar("claude-2", 1, 50, greyed: true), bar("claude-3", 2, 35)],
        nextRefill: .init(at: at("14:10"), poolGain: 65.0 / 3), allFull: false, pace: nil,
        accounts: [detail("claude-1", 80, resets: "15:30"),
                   detail("claude-2", 50, resets: "14:45", usable: false, blocked: "weekly limit until Thu 09:00"),
                   detail("claude-3", 35, resets: "14:10")])
    static let e2 = claude(e2Five, weekly: weekly([40, 0, 30], pace: 0.5))

    /// E3: A 20 (resets 14:10), B 60 (15:30), C 100, all usable: next refill 14:10,
    /// +27% of pool (80/3). At 13:20 that is "reset in 50m".
    static let e3Five = WindowGauge(
        window: .fiveHour, known: 3, total: 3,
        quota: PercentRange(exact: 60), usable: PercentRange(exact: 60),
        bars: [bar("claude-3", 2, 100), bar("claude-2", 1, 60), bar("claude-1", 0, 20)],
        nextRefill: .init(at: at("14:10"), poolGain: 80.0 / 3), allFull: false, pace: nil,
        accounts: [detail("claude-1", 20, resets: "14:10"), detail("claude-2", 60, resets: "15:30"),
                   detail("claude-3", 100)])
    static let e3 = claude(e3Five, weekly: weekly([55, 70, 90], pace: 0.75))

    /// E4: every 5-hour window at 100, all usable: `allFull`, "reset in 5h", no
    /// `nextRefill`.
    static let e4Five = WindowGauge(
        window: .fiveHour, known: 3, total: 3,
        quota: PercentRange(exact: 100), usable: PercentRange(exact: 100),
        bars: [bar("claude-1", 0, 100), bar("claude-2", 1, 100), bar("claude-3", 2, 100)],
        nextRefill: nil, allFull: true, pace: nil,
        accounts: [detail("claude-1", 100), detail("claude-2", 100), detail("claude-3", 100)])
    static let e4 = claude(e4Five, weekly: weekly([62, 48, 75], pace: 0.4))

    /// E4b: all at 100 at 13:00, B cooling down until 13:40: not `allFull`, next
    /// refill 13:40 +33%, "reset in 40m".
    static let e4bFive = WindowGauge(
        window: .fiveHour, known: 3, total: 3,
        quota: PercentRange(exact: 100), usable: PercentRange(exact: 200.0 / 3),
        bars: [bar("claude-1", 0, 100), bar("claude-2", 1, 100, greyed: true), bar("claude-3", 2, 100)],
        nextRefill: .init(at: at("13:40"), poolGain: 100.0 / 3), allFull: false, pace: nil,
        accounts: [detail("claude-1", 100), detail("claude-2", 100, usable: false, blocked: "cooling down until 13:40"),
                   detail("claude-3", 100)])

    /// E8: Codex primary window of 10080 minutes (weekly), no secondary; another
    /// reading with no length goes to `unclassified`, for an account with no bar.
    static let e8Codex = ProviderRow(
        provider: .codex,
        fiveHour: WindowGauge(
            window: .fiveHour, known: 0, total: 2,
            quota: PercentRange(lower: 0, upper: 100), usable: PercentRange(lower: 0, upper: 100),
            bars: [], nextRefill: nil, allFull: false, pace: nil,
            accounts: [detail("codex-1", nil), detail("codex-2", nil)]),
        weekly: WindowGauge(
            window: .weekly, known: 1, total: 2,
            quota: PercentRange(lower: 30, upper: 80), usable: PercentRange(lower: 30, upper: 80),
            bars: [bar("codex-1", 0, 60)], nextRefill: nil, allFull: false, pace: 0.4,
            accounts: [detail("codex-1", 60, resets: "09:00", resetsDay: 25), detail("codex-2", nil)]),
        monthly: nil,
        unclassified: [UnclassifiedDetail(alias: "codex-2", lengthSeconds: nil, usedPercent: 12,
                                          resetsAt: nil, observedAt: at("13:17"))],
        forecast: nil)

    /// Review round 1: the longest subtitle ("Stale 2h 05m ago · 2 of 3 seats known"
    /// beside the refill) must wrap on the left, not truncate the right side.
    /// Color indexes 0, 6 and 7 (account turnover) must give three distinct colors;
    /// weekly gets the oldest-reading age too.
    static let longAux: DashboardModel = {
        let five = WindowGauge(
            window: .fiveHour, known: 2, total: 3,
            quota: PercentRange(lower: 110.0 / 3, upper: 210.0 / 3),
            usable: PercentRange(lower: 110.0 / 3, upper: 210.0 / 3),
            bars: [bar("claude-7", 6, 75), bar("claude-8", 7, 35)],
            nextRefill: .init(at: at("14:55"), poolGain: 65.0 / 3), allFull: false, pace: nil,
            accounts: [detail("claude-7", 75, resets: "16:00", read: "11:15", stale: true),
                       detail("claude-8", 35, resets: "14:55"),
                       AccountDetail(alias: "claude-1", email: nil, remaining: nil,
                                     previous: .init(value: 60, observedAt: at("11:50")),
                                     resetsAt: at("12:00"), observedAt: nil, stale: true, usable: true,
                                     blockedReason: nil)])
        let weekly = WindowGauge(
            window: .weekly, known: 2, total: 3,
            quota: PercentRange(lower: 30, upper: 63.3), usable: PercentRange(lower: 30, upper: 63.3),
            bars: [bar("claude-1", 0, 50), bar("claude-7", 6, 40)], nextRefill: nil, allFull: false,
            pace: 0.6,
            accounts: [detail("claude-1", 50, resets: "09:00", read: "13:10", resetsDay: 26),
                       detail("claude-7", 40, resets: "09:00", read: "11:15", stale: true, resetsDay: 25),
                       detail("claude-8", nil)])
        return DashboardModel(
            generatedAt: now,
            rows: [ProviderRow(provider: .claude, fiveHour: five, weekly: weekly, monthly: nil,
                               unclassified: [], forecast: nil)],
            sources: [.cliproxy: .ok(at: at("13:19"))])
    }()

    /// Claude and Codex rows with a cliproxy failure in the footer.
    static let all = DashboardModel(
        generatedAt: now,
        rows: [
            ProviderRow(provider: .claude, fiveHour: e2Five, weekly: weekly([40, 0, 30], pace: 0.5),
                        monthly: nil, unclassified: [],
                        forecast: ForecastSummary(poolBurnPerHour: 18, lockout: .lockout(from: at("17:09"), to: at("17:20")),
                                                  weekly: [])),
            e8Codex,
        ],
        sources: [.cliproxy: .failing(.unreachable, since: at("13:02"))])

    // MARK: Pool bar scenarios (the approved proposal, 2026-12-16)

    /// Every seat full: three ticks at 100 spread side by side; the weekly has a tie.
    static let tied = DashboardModel(
        generatedAt: now,
        rows: [ProviderRow(provider: .claude, fiveHour: e4Five, weekly: weekly([62, 62, 61], pace: 0.4),
                           monthly: nil, unclassified: [], forecast: nil)],
        sources: [.cliproxy: .ok(at: at("13:19"))])

    /// One seat cooling down: a hollow tick at 0, "1 cooling down".
    static let cooling = DashboardModel(
        generatedAt: now,
        rows: [ProviderRow(provider: .codex, fiveHour: e4bFive, weekly: weekly([80, 68, 74], pace: 0.55),
                           monthly: nil, unclassified: [], forecast: nil)],
        sources: [.cliproxy: .ok(at: at("13:19"))])

    /// Lockout risk: A empty, B blocked by its weekly, C 36: usable 12% of a 27% quota,
    /// a lockout 49 minutes out, and claude-3 running out of its week.
    static let criticalFive = WindowGauge(
        window: .fiveHour, known: 3, total: 3,
        quota: PercentRange(exact: 27), usable: PercentRange(exact: 12),
        bars: [bar("claude-2", 1, 45, greyed: true), bar("claude-3", 2, 36), bar("claude-1", 0, 0)],
        nextRefill: .init(at: at("13:55"), poolGain: 100.0 / 3), allFull: false, pace: nil,
        accounts: [detail("claude-1", 0, resets: "13:55"),
                   detail("claude-2", 45, resets: "15:00", usable: false, blocked: "weekly limit until Thu 09:00"),
                   detail("claude-3", 36, resets: "15:10")])
    static let critical = DashboardModel(
        generatedAt: now,
        rows: [ProviderRow(
            provider: .claude, fiveHour: criticalFive, weekly: weekly([22, 0, 20], pace: 0.45),
            monthly: nil, unclassified: [],
            forecast: ForecastSummary(
                poolBurnPerHour: 24, lockout: .lockout(from: at("14:09"), to: at("14:20")),
                weekly: [WeeklyRunOut(account: AccountID(provider: .claude, identity: "c"), alias: "claude-3",
                                      runOut: at("18:00", day: 25), resets: at("09:00", day: 26))]))],
        sources: [.cliproxy: .ok(at: at("13:19"))])

    static func quota(_ remaining: Double, resets: Date?, read: String = "13:19") -> AntigravityUsage.Quota {
        AntigravityUsage.Quota(remaining: remaining, resetsAt: resets, observedAt: at(read))
    }

    /// The local Antigravity account, read a minute ago.
    static let antigravityUsage = AntigravityUsage(
        gemini: quota(82, resets: at("15:30")), fiveHour: quota(64, resets: at("14:40")),
        weekly: quota(51, resets: at("16:20", day: 26)), checkedAt: at("13:19"), waitingForLogin: false)

    /// Waiting for Antigravity to renew its login: the old values, stale.
    static let antigravityLogin = AntigravityUsage(
        gemini: quota(40, resets: at("15:30"), read: "13:02"), fiveHour: quota(15, resets: at("14:05"), read: "13:02"),
        weekly: quota(28, resets: at("19:20", day: 24), read: "13:02"), checkedAt: at("13:19"),
        waitingForLogin: true)

    /// Claude (E2), Codex (E8) and Antigravity, every source fine.
    static let withAntigravity = DashboardModel(
        generatedAt: now,
        rows: [e2.rows[0], e8Codex],
        sources: [.cliproxy: .ok(at: at("13:19"))],
        antigravity: antigravityUsage)

    /// Antigravity alone, waiting for its login.
    static let antigravityOnly = DashboardModel(
        generatedAt: now, rows: [], sources: [.cliproxy: .notConfigured], antigravity: antigravityLogin)
}
