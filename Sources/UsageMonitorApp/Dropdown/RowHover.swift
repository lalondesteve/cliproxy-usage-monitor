import Foundation
import UsageCore

/// What hovering a provider section shows: each account's value, reset and freshness
/// per window, the old value and its age for unknowns, the next refill, unclassified
/// readings (even for accounts with no bar), and forecast text.
struct RowHover: Equatable, Sendable {
    /// The square before an account, matching its tick on the pool bar.
    enum Swatch: Equatable, Sendable {
        /// A known seat, in its account color.
        case solid(Int)
        /// A blocked seat (Pool rule 4), outlined in its account color.
        case hollow(Int)
        /// No current reading: a muted outline.
        case unknown
        /// Not a seat in a pool (unclassified reading, Antigravity quota).
        case none
    }

    struct Line: Equatable, Sendable {
        let swatch: Swatch
        let label: String
        /// "80%", amber "Blocked", red "0%", muted "—".
        let value: String
        let valueTone: Tone
        let detail: String
        /// Detail in the warning color: stale or blocked.
        let warning: Bool
    }

    struct Section: Equatable, Sendable {
        let title: String
        /// Right of the title, muted ("38% usable · 55% raw quota").
        let meta: String
        let lines: [Line]
        /// Free text under the lines ("Next refill 14:10, +27% of pool").
        let notes: [String]
    }

    let title: String
    let subtitle: String
    let sections: [Section]

    init(row: ProviderRow, clock c: DropdownClock) {
        title = DropdownText.providerName(row.provider)
        let seats = max(row.fiveHour?.total ?? 0, row.weekly?.total ?? 0)
        var sub = [DropdownText.count(seats, "seat")]
        if let since = [row.fiveHour, row.weekly].compactMap({ DropdownText.staleSince($0) }).min() {
            sub.append("stale \(DropdownText.age(since, now: c.now))")
        } else if let oldest = [row.fiveHour, row.weekly].compactMap({ DropdownText.oldestReading($0) }).min() {
            sub.append("updated \(DropdownText.age(oldest, now: c.now))")
        }
        subtitle = sub.joined(separator: " · ")
        var sections: [Section] = []
        if let g = row.fiveHour { sections.append(Self.window(g, name: "5-hour", c)) }
        if let g = row.weekly { sections.append(Self.window(g, name: "Weekly", c)) }
        if !row.unclassified.isEmpty {
            sections.append(Section(
                title: "Unclassified (in no pool)", meta: "",
                lines: row.unclassified.map { Self.unclassified($0, c) },
                notes: []))
        }
        if let f = row.forecast, let s = Self.forecast(f, c) { sections.append(s) }
        self.sections = sections
    }

    static func window(_ g: WindowGauge, name: String, _ c: DropdownClock) -> Section {
        var meta: [String] = []
        if g.window == .fiveHour {
            meta.append("\(DropdownText.percent(g.usable)) usable")
            if let raw = DropdownText.rawQuota(g) { meta.append(raw) }
        } else {
            meta.append("\(DropdownText.percent(g.quota)) left")
            if let p = g.pace { meta.append("\(DropdownText.percent(p * 100)) of week left") }
        }
        var text = meta.joined(separator: " · ")
        if let k = DropdownText.known(g) { text += " (\(k))" }

        let lines = g.accounts.map { a -> Line in
            account(a, bar: g.bars.first { $0.alias == a.alias }, c)
        }
        var notes: [String] = []
        if let r = g.nextRefill {
            notes.append("Next refill \(DropdownText.clock(r.at, c)), \(DropdownText.poolGain(r.poolGain))")
        } else if g.allFull {
            notes.append("All full: a new window starts with the next request")
        }
        return Section(title: name, meta: text, lines: lines, notes: notes)
    }

    static func account(_ a: AccountDetail, bar: GaugeBar?, _ c: DropdownClock) -> Line {
        var parts: [String] = []
        if let email = a.email { parts.append(email) }
        if a.remaining == nil {
            if let p = a.previous {
                parts.append("was \(DropdownText.percent(p.value)) \(DropdownText.age(p.observedAt, now: c.now))")
            } else {
                parts.append("never read")
            }
        }
        if !a.usable {
            var reason = a.blockedReason ?? "not usable"
            if let r = a.remaining { reason += " (\(DropdownText.percent(r)) raw)" }
            parts.append(reason)
        }
        if let r = a.resetsAt { parts.append(DropdownText.reset(r, c)) }
        if let o = a.observedAt, a.remaining != nil {
            parts.append("read \(DropdownText.age(o, now: c.now))")
        }
        if a.stale { parts.append("stale") }

        let swatch: Swatch
        if let bar, a.remaining != nil {
            swatch = a.usable ? .solid(bar.colorIndex) : .hollow(bar.colorIndex)
        } else {
            swatch = .unknown
        }
        let value: String
        let tone: Tone
        if !a.usable {
            (value, tone) = ("Blocked", .warning)
        } else if let r = a.remaining {
            (value, tone) = (DropdownText.percent(r), DropdownText.percent(r) == "0%" ? .error : .normal)
        } else {
            (value, tone) = ("—", .muted)
        }
        return Line(swatch: swatch, label: a.alias, value: value, valueTone: tone,
                    detail: parts.joined(separator: " · "), warning: a.stale || !a.usable)
    }

    static func unclassified(_ u: UnclassifiedDetail, _ c: DropdownClock) -> Line {
        var parts = [DropdownText.windowLength(u.lengthSeconds)]
        if let r = u.resetsAt { parts.append(DropdownText.reset(r, c)) }
        parts.append("read \(DropdownText.age(u.observedAt, now: c.now))")
        return Line(swatch: .none, label: u.alias, value: "\(DropdownText.percent(u.usedPercent)) used",
                    valueTone: .normal, detail: parts.joined(separator: " · "), warning: false)
    }

    static func forecast(_ f: ForecastSummary, _ c: DropdownClock) -> Section? {
        var notes: [String] = []
        if let burn = f.poolBurnPerHour { notes.append("burn \(DropdownText.burnPercent(burn)) of pool per hour") }
        notes.append(DropdownText.lockout(f.lockout, c))
        // A nil runOut means either "lasts until its reset" or "no burn rate", so it
        // says nothing reassuring: only accounts with a run-out time are listed.
        for w in f.weekly {
            guard let text = ForecastText.weekly(w, timeZone: c.timeZone) else { continue }
            notes.append("\(w.alias): weekly \(text)")
        }
        return Section(title: "Forecast", meta: "", lines: [], notes: notes)
    }

    // MARK: Antigravity

    init(antigravity u: AntigravityUsage, clock c: DropdownClock) {
        title = "Antigravity"
        let quotas = [u.gemini, u.fiveHour, u.weekly].compactMap { $0 }
        if u.waitingForLogin {
            subtitle = "Waiting for login"
        } else if let oldest = quotas.map(\.observedAt).min() {
            let stale = quotas.contains { DropdownSection.isStale($0, u) }
            subtitle = "Local account · \(stale ? "stale" : "updated") \(DropdownText.age(oldest, now: c.now))"
        } else {
            subtitle = "Local account"
        }
        var sections = [Section(title: "Gemini", meta: u.gemini.map { "\(DropdownText.percent($0.remaining)) remaining" } ?? "",
                                lines: [Self.quota("Lowest model", u.gemini, u, c)], notes: [])]
        if u.fiveHour != nil || u.weekly != nil {
            sections.append(Section(title: "Included 3P pool (Claude & GPT)", meta: "Shared quota",
                                    lines: [Self.quota("5-hour", u.fiveHour, u, c),
                                            Self.quota("Weekly", u.weekly, u, c)],
                                    notes: []))
        }
        self.sections = sections
    }

    static func quota(_ label: String, _ q: AntigravityUsage.Quota?, _ u: AntigravityUsage,
                      _ c: DropdownClock) -> Line {
        guard let q else {
            return Line(swatch: .none, label: label, value: "—", valueTone: .muted, detail: "unavailable",
                        warning: false)
        }
        var parts: [String] = []
        if let r = q.resetsAt {
            parts.append(r > c.now
                ? "\(DropdownText.reset(r, c)) (in \(DropdownText.duration(minutes: Int((r.timeIntervalSince(c.now) / 60).rounded(.up)))))"
                : DropdownText.reset(r, c))
        }
        parts.append("read \(DropdownText.age(q.observedAt, now: c.now))")
        let stale = DropdownSection.isStale(q, u)
        if stale { parts.append("stale") }
        let value = DropdownText.percent(q.remaining)
        return Line(swatch: .none, label: label, value: value, valueTone: value == "0%" ? .error : .normal,
                    detail: parts.joined(separator: " · "), warning: stale)
    }
}
