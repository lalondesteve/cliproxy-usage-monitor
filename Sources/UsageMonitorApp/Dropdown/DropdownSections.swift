import Foundation
import UsageCore

/// A run of subtitle text with its own tone ("Stale 42m ago" in amber, then muted).
struct Span: Equatable, Sendable {
    let text: String
    var tone: Tone = .muted
}

/// The pill at the right of a provider header. Worst state wins.
struct Badge: Equatable, Sendable {
    let text: String
    let tone: Tone
}

/// One meter row: label, pool bar, headline, and the subtitle under the bar.
struct Meter: Equatable, Sendable {
    let label: String
    let bar: PoolBar
    let value: String
    let valueTone: Tone
    /// Joined with " · " on the left of the subtitle; may wrap.
    let left: [Span]
    /// Right of the subtitle; never truncated.
    let right: String?
}

/// One provider section of the dropdown: header, meters, and its hover card.
struct DropdownSection: Equatable, Sendable {
    enum Item: Equatable, Sendable {
        case meter(Meter)
        /// A small caption between meters ("Included 3P pool · Claude & GPT").
        case caption(String)
    }

    let id: String
    let name: String
    /// "3 seats", "1 account".
    let meta: String
    let badge: Badge
    let items: [Item]
    let hover: RowHover

    var meters: [Meter] {
        items.compactMap { if case .meter(let m) = $0 { m } else { nil } }
    }

    func meter(_ label: String) -> Meter? { meters.first { $0.label == label } }

    /// Every section the dropdown shows, in order: cliproxy providers, then Antigravity.
    static func all(_ model: DashboardModel, clock: DropdownClock) -> [DropdownSection] {
        model.rows.map { DropdownSection(row: $0, clock: clock) }
            + (model.antigravity.map { [DropdownSection(antigravity: $0, clock: clock)] } ?? [])
    }

    // MARK: cliproxy providers

    init(row: ProviderRow, clock c: DropdownClock) {
        id = DropdownText.providerName(row.provider)
        name = id
        let seats = max(row.fiveHour?.total ?? 0, row.weekly?.total ?? 0)
        meta = DropdownText.count(seats, "seat")
        badge = Self.badge(row, c)
        var items: [Item] = [.meter(Self.fiveHour(row, c))]
        if let w = row.weekly { items.append(.meter(Self.weekly(w, forecast: row.forecast, c))) }
        self.items = items
        hover = RowHover(row: row, clock: c)
    }

    /// Red: out of usable 5-hour quota, or a projected lockout. Amber: blocked or
    /// cooling seats, stale readings. Muted: no 5-hour reading. Green otherwise.
    static func badge(_ row: ProviderRow, _ c: DropdownClock) -> Badge {
        let five = row.fiveHour
        if let five, five.total > 0, let usable = five.usable, usable.upper <= 0 {
            let back = five.nextRefill.map { " · back \(DropdownText.clock($0.at, c))" } ?? ""
            return Badge(text: "Out\(back)", tone: .error)
        }
        if case .lockout(let from, _) = row.forecast?.lockout {
            return Badge(text: "Lockout \(DropdownText.clock(from, c))", tone: .error)
        }
        let blocked = five?.accounts.filter { !$0.usable } ?? []
        if !blocked.isEmpty {
            let cooling = blocked.allSatisfy { $0.blockedReason?.hasPrefix("cooling down") ?? false }
            return Badge(text: cooling ? "\(blocked.count) cooling down"
                                       : "\(DropdownText.count(blocked.count, "seat")) blocked",
                         tone: .warning)
        }
        if let since = [five, row.weekly].compactMap({ DropdownText.staleSince($0) }).min() {
            return Badge(text: "Stale \(DropdownText.elapsed(since, now: c.now))", tone: .warning)
        }
        guard let five, five.known > 0 else { return Badge(text: "No 5h data", tone: .muted) }
        return Badge(text: five.allFull ? "All full" : "OK", tone: .ok)
    }

    /// 5h: the usable share (as in the menubar), with the next refill under it and the
    /// raw quota on the right when it differs.
    static func fiveHour(_ g: WindowGauge?, lockoutSoon: Bool = false, _ c: DropdownClock) -> Meter {
        guard let g else { return unavailable("5h") }
        guard g.total > 0, let usable = g.usable else { return noSeats("5h") }
        if g.known == 0 {
            return Meter(label: "5h", bar: PoolBar(lower: 0, upper: 0, allUnknown: true), value: "Unknown",
                         valueTone: .muted,
                         left: [Span(text: "No 5h readings yet (0 of \(g.total))")], right: nil)
        }
        let low = usable.upper <= PoolBar.lowThreshold || lockoutSoon
        let stale = DropdownText.isStale(g)
        let bar = PoolBar(lower: usable.lower, upper: usable.upper,
                          tone: stale ? .stale : low ? .low : .healthy,
                          seats: g.total > 1 ? g.bars : [])
        var status: [Span] = []
        if let since = DropdownText.staleSince(g) {
            status.append(Span(text: "Stale \(DropdownText.age(since, now: c.now))", tone: .warning))
        }
        if g.known < g.total { status.append(Span(text: "\(g.known) of \(g.total) seats known")) }
        let raw = DropdownText.rawQuota(g)
        var left = status
        var right = raw
        if g.allFull {
            left.append(Span(text: "All seats ready"))
        } else if let r = g.nextRefill {
            // With a status already on the left and no raw quota to show, the refill
            // moves right in its short form so the line doesn't wrap.
            if !status.isEmpty && raw == nil {
                right = DropdownText.refillShort(r, c)
            } else {
                left.append(Span(text: DropdownText.refill(r, c)))
            }
        }
        return Meter(label: "5h", bar: bar, value: DropdownText.percent(usable),
                     valueTone: usable.upper <= 0 ? .error : low ? .warning : .normal,
                     left: left, right: right)
    }

    static func fiveHour(_ row: ProviderRow, _ c: DropdownClock) -> Meter {
        fiveHour(row.fiveHour, lockoutSoon: DropdownText.lockoutSoon(row.forecast, c), c)
    }

    /// Weekly: the quota, the pace caret (all seats known), and the pace verdict or a
    /// run-out warning under it, the soonest weekly reset on the right.
    static func weekly(_ g: WindowGauge, forecast: ForecastSummary?, _ c: DropdownClock) -> Meter {
        guard g.total > 0, let quota = g.quota else { return noSeats("Weekly") }
        let reset = DropdownText.nextReset(g, now: c.now).map { DropdownText.reset($0, c) }
        if g.known == 0 {
            return Meter(label: "Weekly", bar: PoolBar(lower: 0, upper: 0, allUnknown: true),
                         value: "Unknown", valueTone: .muted,
                         left: [Span(text: "No weekly readings yet")], right: reset)
        }
        let low = quota.upper <= PoolBar.lowThreshold
        let stale = DropdownText.isStale(g)
        let complete = g.known == g.total
        let bar = PoolBar(lower: quota.lower, upper: quota.upper,
                          tone: stale ? .stale : low ? .low : .healthy,
                          seats: g.total > 1 ? g.bars : [],
                          pace: complete ? g.pace : nil)
        var left: [Span] = []
        if let since = DropdownText.staleSince(g) {
            left.append(Span(text: "Stale \(DropdownText.age(since, now: c.now))", tone: .warning))
        }
        if let runOut = forecast.flatMap({ DropdownText.runOutWarning($0, c) }) {
            left.append(Span(text: runOut, tone: .warning))
        } else if !complete {
            left.append(Span(text: "\(g.known) of \(g.total) seats known"))
        } else if let pace = g.pace {
            let verdict = DropdownText.paceVerdict(remaining: quota.lower, pace: pace)
            left.append(Span(text: stale ? verdict.text : verdict.text + " (\(DropdownText.percent(pace * 100)) of week left)",
                             tone: verdict.behind ? .warning : .muted))
        }
        return Meter(label: "Weekly", bar: bar, value: DropdownText.percent(quota),
                     valueTone: quota.upper <= 0 ? .error : low ? .warning : .normal,
                     left: left, right: reset)
    }

    private static func unavailable(_ label: String) -> Meter {
        Meter(label: label, bar: .empty, value: "--", valueTone: .muted, left: [], right: nil)
    }

    private static func noSeats(_ label: String) -> Meter {
        Meter(label: label, bar: .empty, value: "--", valueTone: .muted,
              left: [Span(text: "No enabled accounts")], right: nil)
    }

    // MARK: Antigravity

    init(antigravity u: AntigravityUsage, clock c: DropdownClock) {
        id = "Antigravity"
        name = id
        meta = DropdownText.count(1, "account")
        badge = Self.badge(u, c)
        var items: [Item] = [.meter(Self.quota("Gemini", u.gemini, first: true, u, c))]
        if u.fiveHour != nil || u.weekly != nil {
            items.append(.caption("Included 3P pool · Claude & GPT"))
            items.append(.meter(Self.quota("5h", u.fiveHour, first: false, u, c)))
            items.append(.meter(Self.quota("Weekly", u.weekly, first: false, u, c)))
        }
        self.items = items
        hover = RowHover(antigravity: u, clock: c)
    }

    static func isStale(_ q: AntigravityUsage.Quota, _ u: AntigravityUsage) -> Bool {
        u.waitingForLogin || q.observedAt < u.checkedAt
    }

    static func badge(_ u: AntigravityUsage, _ c: DropdownClock) -> Badge {
        let named = [("Gemini", u.gemini), ("5h", u.fiveHour), ("Weekly", u.weekly)]
        if let out = named.first(where: { ($0.1?.remaining ?? 1) <= 0 }), let q = out.1 {
            let back = q.resetsAt.map { " · back \(DropdownText.clock($0, c))" } ?? ""
            return Badge(text: "\(out.0) out\(back)", tone: .error)
        }
        if u.waitingForLogin { return Badge(text: "Login needed", tone: .warning) }
        let quotas = named.compactMap(\.1)
        if let since = quotas.filter({ isStale($0, u) }).map(\.observedAt).min() {
            return Badge(text: "Stale \(DropdownText.elapsed(since, now: c.now))", tone: .warning)
        }
        return quotas.isEmpty ? Badge(text: "No data", tone: .muted) : Badge(text: "OK", tone: .ok)
    }

    /// A single-account meter: no ticks. The first one carries the login notice.
    static func quota(_ label: String, _ q: AntigravityUsage.Quota?, first: Bool,
                      _ u: AntigravityUsage, _ c: DropdownClock) -> Meter {
        let login = first && u.waitingForLogin ? [Span(text: "Waiting for Antigravity login", tone: .warning)] : []
        guard let q else {
            let left = login.isEmpty && !u.waitingForLogin ? [Span(text: "Quota unavailable", tone: .warning)] : login
            return Meter(label: label, bar: .empty, value: "--", valueTone: .muted, left: left, right: nil)
        }
        let stale = isStale(q, u)
        let low = q.remaining <= PoolBar.lowThreshold
        var left = login
        if stale && login.isEmpty {
            left.append(Span(text: "Stale \(DropdownText.age(q.observedAt, now: c.now))", tone: .warning))
        } else if label == "Gemini" && login.isEmpty {
            left.append(Span(text: "Lowest across Gemini models"))
        }
        return Meter(label: label,
                     bar: PoolBar(lower: q.remaining, upper: q.remaining,
                                  tone: stale ? .stale : low ? .low : .healthy),
                     value: DropdownText.percent(q.remaining),
                     valueTone: q.remaining <= 0 ? .error : low ? .warning : .normal,
                     left: left,
                     right: q.resetsAt.map { DropdownText.countdown(to: $0, now: c.now) })
    }
}

/// The line at the bottom of the dropdown: a source in trouble (or "All sources
/// synced") on the left, the age of the oldest fresh reading on the right (plan.md
/// Pool rule 6).
struct DropdownFooter: Equatable, Sendable {
    let left: String
    let tone: Tone
    let right: String?

    init(model: DashboardModel, clock c: DropdownClock) {
        if let status = Self.problem(in: model) {
            let s = DropdownText.sourceStatus(status, c)
            left = s.text
            tone = s.severity == .error ? .error : .warning
        } else if model.antigravity?.waitingForLogin == true {
            left = "Antigravity: waiting for login"
            tone = .warning
        } else {
            left = "All sources synced"
            tone = .muted
        }
        right = Self.oldestFresh(model, fallback: model.sources[.cliproxy])
            .map { "Updated \(DropdownText.age($0, now: c.now))" }
    }

    static func problem(in model: DashboardModel) -> SourceStatus? {
        guard let status = model.sources[.cliproxy] else { return nil }
        switch status {
        case .authStopped, .failing: return status
        case .notConfigured, .ok: return nil
        }
    }

    /// The oldest reading that isn't stale, across every provider and Antigravity;
    /// without one, the last successful cliproxy poll.
    static func oldestFresh(_ model: DashboardModel, fallback: SourceStatus?) -> Date? {
        var dates = model.rows.flatMap { [$0.fiveHour, $0.weekly] }.compactMap { $0 }
            .flatMap(\.accounts)
            .compactMap { $0.remaining != nil && !$0.stale ? $0.observedAt : nil }
        if let u = model.antigravity {
            dates += [u.gemini, u.fiveHour, u.weekly].compactMap { $0 }
                .filter { !DropdownSection.isStale($0, u) }.map(\.observedAt)
        }
        if let oldest = dates.min() { return oldest }
        if case .ok(let at) = fallback { return at }
        return nil
    }
}
