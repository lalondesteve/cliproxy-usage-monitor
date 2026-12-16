import AppKit
import Foundation
import SwiftUI
import Testing
import UsageCore
@testable import UsageMonitorApp

@Suite("T9b dropdown")
struct T9bDropdownTests {
    typealias E = T9bExamples

    // MARK: pool bar

    private func bar(_ m: Meter?) throws -> PoolBar { try #require(m).bar }

    @Test func poolBarFillsToThePrintedShareWithATickPerSeat() throws {
        // E2: usable 38% fills the bar; claude-2 (50 left) is blocked by its weekly, so
        // it counts 0 in the usable share and sits hollow at 0.
        let b = try bar(DropdownSection(row: E.e2.rows[0], clock: E.clock).meter("5h"))
        let layout = poolBarLayout(b, width: 200)
        #expect(abs(layout.fillMaxX - 200 * 115 / 300) < 0.001)
        #expect(layout.hatch == nil)
        #expect(layout.tone == .healthy)
        #expect(layout.ticks.map(\.alias) == ["claude-2", "claude-3", "claude-1"])
        #expect(layout.ticks.map(\.hollow) == [true, false, false])
        #expect(layout.ticks.map(\.colorIndex) == [1, 2, 0])
        #expect(layout.ticks.map(\.centerX) == [PoolBarLayout.hollowTickWidth / 2, 70, 160])
        #expect(layout.paceX == nil)
    }

    @Test func partlyUnknownPoolsHatchTheUnknownSpan() throws {
        // E1: 41-74% with claude-3 unknown: solid to 41, hatched to 74, ticks for the
        // two known seats only.
        let layout = poolBarLayout(try bar(DropdownSection(row: E.e1.rows[0], clock: E.clock).meter("5h")),
                                   width: 300)
        #expect(abs(layout.fillMaxX - 123) < 0.001)
        let hatch = try #require(layout.hatch)
        #expect(abs(hatch.lowerBound - 123) < 0.001 && abs(hatch.upperBound - 223) < 0.001)
        #expect(layout.ticks.map(\.alias) == ["claude-2", "claude-1"])
        #expect(layout.ticks.map(\.centerX) == [159, 210])
    }

    @Test func aPoolWithNoReadingIsHatchedAndUnknown() throws {
        // E8: Codex has no 5h reading for either seat.
        let m = try #require(DropdownSection(row: E.e8Codex, clock: E.clock).meter("5h"))
        #expect(m.bar.allUnknown)
        #expect(m.value == "Unknown")
        #expect(m.valueTone == .muted)
        #expect(m.left == [Span(text: "No 5h readings yet (0 of 2)")])
        let layout = poolBarLayout(m.bar, width: 200)
        #expect(layout.fillMaxX == 0 && layout.hatch == nil && layout.ticks.isEmpty)
    }

    @Test func collidingTicksSpreadSideBySideInsideTheBar() {
        // E4: three seats at 100 fan out leftwards from the right edge, in color order.
        let full = seatTicks(E.e4Five.bars, width: 200)
        let edge = PoolBarLayout.hollowTickWidth / 2
        let s = PoolBarLayout.tickSpacing
        #expect(full.map(\.alias) == ["claude-1", "claude-2", "claude-3"])
        #expect(full.map(\.centerX) == [200 - edge - 2 * s, 200 - edge - s, 200 - edge])
        // A tie in the middle (62, 62, 61) spreads around its mean.
        let tie = seatTicks([E.bar("a", 0, 62), E.bar("b", 1, 62), E.bar("c", 2, 61)], width: 200)
        #expect(tie.map(\.alias) == ["c", "a", "b"])
        let mean = CGFloat(122 + 124 + 124) / 3
        #expect(tie.map(\.centerX) == [mean - s, mean, mean + s])
        // Two seats at 0, one blocked and one empty, sit side by side from the left edge.
        let zero = seatTicks([E.bar("x", 3, 0), E.bar("y", 1, 50, greyed: true)], width: 200)
        #expect(zero.map(\.alias) == ["y", "x"])
        #expect(zero.map(\.hollow) == [true, false])
        #expect(zero.map(\.centerX) == [edge, edge + s])
    }

    @Test func spreadClustersThatTouchMerge() {
        // 10 and 10 spread to 7.5 and 12.5 (in %, at width 200: 15 and 25 pt); 12.5 sits
        // outside the first cluster's 2.2 points but would land 0 pt from its right tick.
        let ticks = seatTicks([E.bar("a", 0, 10), E.bar("b", 1, 10), E.bar("c", 2, 12.5)], width: 200)
        let xs = ticks.map(\.centerX)
        #expect(ticks.map(\.alias) == ["a", "b", "c"])
        for (l, r) in zip(xs, xs.dropFirst()) { #expect(r - l >= PoolBarLayout.tickSpacing - 0.0001) }
        let mean = CGFloat(20 + 20 + 25) / 3
        #expect(abs(xs[1] - mean) < 0.0001)
    }

    @Test func ticksStayInsideTheBar() {
        let crowd = (0..<9).map { E.bar("s\($0)", $0, Double($0 % 3 == 0 ? 0 : 100), greyed: $0 == 3) }
        for width in [60.0, 200.0] {
            let ticks = seatTicks(crowd, width: width)
            #expect(ticks.count == 9)
            #expect(ticks.allSatisfy { $0.minX >= 0 && $0.maxX <= width })
        }
        #expect(seatTicks([], width: 200).isEmpty)
    }

    @Test func singleAccountMetersHaveNoTicks() throws {
        // Antigravity is one account, and a one-seat pool's tick would only repeat the fill.
        let ag = DropdownSection(antigravity: E.antigravityUsage, clock: E.clock)
        #expect(ag.meters.map(\.label) == ["Gemini", "5h", "Weekly"])
        #expect(ag.meters.allSatisfy { $0.bar.seats.isEmpty && $0.bar.pace == nil })
        let one = WindowGauge(window: .fiveHour, known: 1, total: 1, quota: PercentRange(exact: 50),
                              usable: PercentRange(exact: 50), bars: [E.bar("solo", 0, 50)], nextRefill: nil,
                              allFull: false, pace: nil, accounts: [E.detail("solo", 50)])
        #expect(DropdownSection.fiveHour(one, E.clock).bar.seats.isEmpty)
    }

    @Test func weeklyPaceCaretOnlyWithEverySeatKnown() throws {
        // E2 weekly: pace 50% -> caret at the middle. E8 Codex weekly: 1 of 2 known, no caret.
        let w = try bar(DropdownSection(row: E.e2.rows[0], clock: E.clock).meter("Weekly"))
        #expect(poolBarLayout(w, width: 200).paceX == 100)
        let codex = try bar(DropdownSection(row: E.e8Codex, clock: E.clock).meter("Weekly"))
        #expect(codex.pace == nil)
        #expect(poolBarLayout(codex, width: 200).paceX == nil)
    }

    @Test func fillToneFollowsStalenessAndLowShares() throws {
        #expect(try bar(DropdownSection(row: E.longAux.rows[0], clock: E.clock).meter("5h")).tone == .stale)
        let critical = DropdownSection(row: E.critical.rows[0], clock: E.clock)
        let five = try #require(critical.meter("5h"))
        #expect(five.bar.tone == .low)
        #expect(five.valueTone == .warning)
        #expect(try bar(critical.meter("Weekly")).tone == .low)
        // A lockout within the hour turns a healthy share low too.
        #expect(DropdownText.lockoutSoon(E.critical.rows[0].forecast, E.clock))
        #expect(!DropdownText.lockoutSoon(E.all.rows[0].forecast, E.clock))
        #expect(try bar(DropdownSection(row: E.e3.rows[0], clock: E.clock).meter("5h")).tone == .healthy)
    }

    @Test func colorIndexesPastThePaletteGetTheirOwnColors() {
        // The store never reuses a color index, so 0 and 6 can be on screen together.
        func rgb(_ c: Color) -> (Double, Double, Double) {
            let n = NSColor(c).usingColorSpace(.sRGB)!
            return (n.redComponent, n.greenComponent, n.blueComponent)
        }
        func distance(_ a: Color, _ b: Color) -> Double {
            let (x, y) = (rgb(a), rgb(b))
            return abs(x.0 - y.0) + abs(x.1 - y.1) + abs(x.2 - y.2)
        }
        // The user's four colors (2026-11-23), in order, in both schemes.
        let four: [(Double, Double, Double)] = [(0xFF, 0x9E, 0x64), (0x7A, 0xA2, 0xF7), (0x9E, 0xCE, 0x6A),
                                                (0xBB, 0x9A, 0xF7)].map { ($0.0 / 255, $0.1 / 255, $0.2 / 255) }
        for p in [DropdownPalette.light, .dark] {
            #expect(p.series.count == 4)
            for (c, want) in zip(p.series, four) {
                let got = rgb(c)
                // Swift 6.2 times out type-checking this sum inside #expect, so it is computed first.
                let error: Double = abs(got.0 - want.0) + abs(got.1 - want.1) + abs(got.2 - want.2)
                #expect(error < 0.01)
            }
            for i in 0..<p.series.count { #expect(p.fill(.series(i)) == p.series[i]) }
            #expect(distance(p.fill(.series(0)), p.fill(.series(6))) > 0.3)
            #expect(distance(p.fill(.series(6)), p.fill(.series(7))) > 0.3)
            // Stable: the same index always gives the same color.
            #expect(rgb(p.fill(.series(9))) == rgb(p.fill(.series(9))))
        }
    }

    // MARK: sections

    @Test func pooledNumbers() {
        // E1: range; E2: usable as the headline, the raw quota under the bar.
        #expect(DropdownText.headline(E.e1Five) == "41-74%")
        #expect(DropdownText.known(E.e1Five) == "2 of 3 known")
        #expect(DropdownText.headline(E.e2Five) == "38%")
        #expect(DropdownText.rawQuota(E.e2Five) == "55% raw quota")
        #expect(DropdownText.rawQuota(E.e3Five) == nil)
        #expect(DropdownText.known(E.e3Five) == nil)
        // The weekly gauge shows the quota.
        #expect(DropdownText.headline(E.e8Codex.weekly) == "30-80%")
        #expect(DropdownText.headline(nil) == "--")
    }

    @Test func headerCaptionCountAndBadge() {
        let claude = DropdownSection(row: E.e2.rows[0], clock: E.clock)
        #expect(claude.name == "Claude")
        #expect(claude.meta == "3 seats")
        #expect(claude.meters.map(\.label) == ["5h", "Weekly"])
        #expect(DropdownSection(row: E.e8Codex, clock: E.clock).meta == "2 seats")
        #expect(DropdownSection(antigravity: E.antigravityUsage, clock: E.clock).meta == "1 account")
    }

    @Test func badgeWorstStateWins() {
        func badge(_ row: ProviderRow) -> Badge { DropdownSection.badge(row, E.clock) }
        #expect(badge(E.e2.rows[0]) == Badge(text: "1 seat blocked", tone: .warning))
        #expect(badge(E.cooling.rows[0]) == Badge(text: "1 cooling down", tone: .warning))
        #expect(badge(E.longAux.rows[0]) == Badge(text: "Stale 2h 05m", tone: .warning))
        #expect(badge(E.e8Codex) == Badge(text: "No 5h data", tone: .muted))
        #expect(badge(E.e4.rows[0]) == Badge(text: "All full", tone: .ok))
        #expect(badge(E.e3.rows[0]) == Badge(text: "OK", tone: .ok))
        // A lockout beats a blocked seat; being out beats both.
        #expect(badge(E.all.rows[0]) == Badge(text: "Lockout 17:09", tone: .error))
        #expect(badge(E.critical.rows[0]) == Badge(text: "Lockout 14:09", tone: .error))
        let out = WindowGauge(window: .fiveHour, known: 2, total: 2, quota: PercentRange(exact: 25),
                              usable: PercentRange(exact: 0),
                              bars: [E.bar("a", 0, 50, greyed: true), E.bar("b", 1, 0)],
                              nextRefill: .init(at: E.at("14:10"), poolGain: 50), allFull: false, pace: nil,
                              accounts: [E.detail("a", 50, usable: false, blocked: "weekly limit"),
                                         E.detail("b", 0)])
        let row = ProviderRow(provider: .codex, fiveHour: out, weekly: nil, monthly: nil, unclassified: [],
                              forecast: E.all.rows[0].forecast)
        #expect(badge(row) == Badge(text: "Out · back 14:10", tone: .error))
    }

    @Test func fiveHourSubtitle() throws {
        // E2: the refill on the left, the raw quota on the right.
        let e2 = try #require(DropdownSection(row: E.e2.rows[0], clock: E.clock).meter("5h"))
        #expect(e2.value == "38%")
        #expect(e2.left == [Span(text: "Refill +22% in 50m (14:10)")])
        #expect(e2.right == "55% raw quota")
        // E3: next refill 14:10, +27% of pool, at 13:20.
        let e3 = try #require(DropdownSection(row: E.e3.rows[0], clock: E.clock).meter("5h"))
        #expect(e3.left == [Span(text: "Refill +27% in 50m (14:10)")])
        #expect(e3.right == nil)
        // E4: all full and usable.
        let e4 = try #require(DropdownSection(row: E.e4.rows[0], clock: E.clock).meter("5h"))
        #expect(e4.left == [Span(text: "All seats ready")])
        // E1: 2 of 3 known; with no raw quota to show, the refill moves right.
        let e1 = try #require(DropdownSection(row: E.e1.rows[0], clock: E.clock).meter("5h"))
        #expect(e1.left == [Span(text: "2 of 3 seats known")])
        #expect(e1.right == "+10% in 1h 20m")
        // A refill time already past.
        #expect(DropdownText.refillShort(.init(at: E.at("13:00"), poolGain: 30), E.clock) == "+30% due")
    }

    @Test func weeklySubtitle() throws {
        func weekly(_ row: ProviderRow) throws -> Meter {
            try #require(DropdownSection(row: row, clock: E.clock).meter("Weekly"))
        }
        // E2: 23% left with half the week to go.
        let e2 = try weekly(E.e2.rows[0])
        #expect(e2.value == "23%")
        #expect(e2.left == [Span(text: "Behind pace (50% of week left)", tone: .warning)])
        #expect(e2.right == "resets Thu 09:00")
        #expect(try weekly(E.e3.rows[0]).left == [Span(text: "On pace (75% of week left)")])
        #expect(try weekly(E.e4.rows[0]).left == [Span(text: "Ahead of pace (40% of week left)")])
        // E8: one seat known, no caret, the soonest reset on the right.
        let codex = try weekly(E.e8Codex)
        #expect(codex.left == [Span(text: "1 of 2 seats known")])
        #expect(codex.right == "resets Wed 09:00")
        // A weekly run-out replaces the pace.
        #expect(try weekly(E.critical.rows[0]).left == [Span(text: "claude-3 runs out Wed 18:00", tone: .warning)])
    }

    @Test func paceVerdictTolerance() {
        #expect(DropdownText.paceVerdict(remaining: 59, pace: 0.6) == ("On pace", false))
        #expect(DropdownText.paceVerdict(remaining: 71, pace: 0.6) == ("Ahead of pace", false))
        #expect(DropdownText.paceVerdict(remaining: 49, pace: 0.6) == ("Behind pace", true))
    }

    @Test func weeklyNextResetIsTheSoonestAhead() {
        // E1 weekly: every account resets Thu 26 09:00; now is Sun 22 13:20.
        #expect(DropdownText.nextReset(E.e1.rows[0].weekly, now: E.now) == E.at("09:00", day: 26))
        // Past resets don't count; with none ahead there's nothing to show.
        #expect(DropdownText.nextReset(E.e1.rows[0].weekly, now: E.at("10:00", day: 26)) == nil)
        #expect(DropdownText.nextReset(nil, now: E.now) == nil)
        #expect(DropdownText.countdown(to: E.at("14:55"), now: E.now) == "resets in 1h 35m")
        #expect(DropdownText.countdown(to: E.at("13:00"), now: E.now) == "reset due")
    }

    @Test func rowAgesOnlyWhenStale() throws {
        // Fresh rows carry no age under the bar (the footer has it).
        for row in [E.e1, E.e2, E.e3, E.e4].map({ $0.rows[0] }) {
            for m in DropdownSection(row: row, clock: E.clock).meters {
                #expect(!m.left.contains { $0.text.contains("ago") })
            }
        }
        // claude-7's 5h reading is 2h 05m old.
        let stale = try #require(DropdownSection(row: E.longAux.rows[0], clock: E.clock).meter("5h"))
        #expect(stale.left.first == Span(text: "Stale 2h 05m ago", tone: .warning))
        #expect(stale.left.dropFirst().first == Span(text: "2 of 3 seats known"))
    }

    @Test func nextRefillGainInHover() {
        let hover = RowHover(row: E.e3.rows[0], clock: E.clock)
        #expect(hover.sections[0].notes.contains("Next refill 14:10, +27% of pool"))
        let full = RowHover(row: E.e4.rows[0], clock: E.clock)
        #expect(full.sections[0].notes == ["All full: a new window starts with the next request"])
    }

    // MARK: Antigravity

    @Test func antigravitySection() throws {
        let s = DropdownSection(antigravity: E.antigravityUsage, clock: E.clock)
        #expect(s.badge == Badge(text: "OK", tone: .ok))
        #expect(s.items.contains(.caption("Included 3P pool · Claude & GPT")))
        let gemini = try #require(s.meter("Gemini"))
        #expect(gemini.value == "82%")
        #expect(gemini.left == [Span(text: "Lowest across Gemini models")])
        #expect(gemini.right == "resets in 2h 10m")
        #expect(s.meter("5h")?.right == "resets in 1h 20m")
        #expect(s.meter("Weekly")?.right == "resets in 4d 3h")
        #expect(s.meter("5h")?.left == [])
        #expect(s.hover.sections.map(\.title) == ["Gemini", "Included 3P pool (Claude & GPT)"])
        #expect(s.hover.sections[1].lines.map(\.label) == ["5-hour", "Weekly"])
        #expect(s.hover.sections[0].lines[0].detail == "resets 15:30 (in 2h 10m) · read 1m ago")
    }

    @Test func antigravityWaitingForLogin() throws {
        let s = DropdownSection(antigravity: E.antigravityLogin, clock: E.clock)
        #expect(s.badge == Badge(text: "Login needed", tone: .warning))
        let gemini = try #require(s.meter("Gemini"))
        #expect(gemini.left == [Span(text: "Waiting for Antigravity login", tone: .warning)])
        #expect(gemini.bar.tone == .stale)
        #expect(s.meter("5h")?.left == [Span(text: "Stale 18m ago", tone: .warning)])
        #expect(s.hover.subtitle == "Waiting for login")
        #expect(s.hover.sections[0].lines[0].warning)
    }

    // MARK: footer

    @Test func footerConsolidatesFreshness() {
        // Healthy: the oldest fresh reading across providers (13:18).
        let ok = DropdownFooter(model: E.withAntigravity, clock: E.clock)
        #expect(ok.left == "All sources synced")
        #expect(ok.tone == .muted)
        #expect(ok.right == "Updated 2m ago")
        // A source in trouble takes the left, the age stays on the right.
        let failing = DropdownFooter(model: E.all, clock: E.clock)
        #expect(failing.left == "cliproxy: unreachable since 13:02, retrying")
        #expect(failing.tone == .warning)
        #expect(failing.right == "Updated 2m ago")
        let stopped = DashboardModel(generatedAt: E.now, rows: E.e2.rows,
                                     sources: [.cliproxy: .authStopped(.unauthorized)])
        #expect(DropdownFooter(model: stopped, clock: E.clock).tone == .error)
        // Stale readings don't count; without fresh ones, the last good poll does.
        let staleOnly = DashboardModel(generatedAt: E.now, rows: [], sources: [.cliproxy: .ok(at: E.at("13:17"))],
                                       antigravity: E.antigravityLogin)
        let staleFooter = DropdownFooter(model: staleOnly, clock: E.clock)
        #expect(staleFooter.left == "Antigravity: waiting for login")
        #expect(staleFooter.tone == .warning)
        #expect(staleFooter.right == "Updated 3m ago")
    }

    // MARK: hover

    @MainActor @Test func unclassifiedReadingIsReachableFromTheRowHover() {
        // E8: codex-2 has no bar in any window, only an unclassified reading.
        let row = E.e8Codex
        let allBars = [row.fiveHour, row.weekly].compactMap { $0 }.flatMap(\.bars)
        #expect(!allBars.contains { $0.alias == "codex-2" })

        let section = DropdownSection(row: row, clock: E.clock).hover.sections
            .first { $0.title.hasPrefix("Unclassified") }
        let line = section?.lines.first
        #expect(line?.label == "codex-2")
        #expect(line?.value == "12% used")
        #expect(line?.detail == "no window length · read 3m ago")
        #expect(line?.swatch == RowHover.Swatch.none)
    }

    @Test func hoverShowsUnknownsWithTheirPreviousValueAndAge() {
        // E5b: A used 40 at 11:50, resets 12:00; at 12:05 the counter moved, so A is
        // unknown, the hover shows the previous 60% with its age, and the unproven
        // 12:00 reset reads as past.
        let a = AccountDetail(alias: "claude-1", email: nil, remaining: nil,
                              previous: .init(value: 60, observedAt: E.at("11:50")),
                              resetsAt: E.at("12:00"), observedAt: nil, stale: false, usable: true,
                              blockedReason: nil)
        let at1205 = DropdownClock(now: E.at("12:05"), timeZone: E.utc)
        let line = RowHover.account(a, bar: nil, at1205)
        #expect(line.value == "—")
        #expect(line.valueTone == .muted)
        #expect(line.swatch == .unknown)
        #expect(line.detail == "was 60% 15m ago · reset 12:00 passed")
        // A future reset keeps the future tense.
        #expect(DropdownText.reset(E.at("12:30"), at1205) == "resets 12:30")
        #expect(DropdownText.reset(E.at("12:05"), at1205) == "reset 12:05 passed")
        let never = RowHover.account(E.detail("claude-3", nil), bar: nil, E.clock)
        #expect(never.detail == "claude-3@example.com · never read")
    }

    @Test func weeklyRunOutListsOnlyAccountsWithARunOutTime() {
        // runOut nil means "lasts until reset" or "no burn rate": not shown at all.
        let id = { AccountID(provider: .claude, identity: $0) }
        let f = ForecastSummary(poolBurnPerHour: nil, lockout: .safe, weekly: [
            WeeklyRunOut(account: id("a"), alias: "claude-1", runOut: E.at("18:00", day: 25),
                         resets: E.at("09:00", day: 26)),
            WeeklyRunOut(account: id("b"), alias: "claude-2", runOut: nil, resets: E.at("09:00", day: 27)),
        ])
        let notes = RowHover.forecast(f, E.clock)?.notes ?? []
        #expect(notes == ["safe for 5h", "claude-1: weekly runs out Wed 18:00, resets Thu 09:00"])
        #expect(!notes.contains { $0.contains("claude-2") })
        // A forecast with only a nil run-out: that account is left out, the lockout
        // note stays.
        let none = ForecastSummary(poolBurnPerHour: nil, lockout: .insufficientData, weekly: [
            WeeklyRunOut(account: id("b"), alias: "claude-2", runOut: nil, resets: nil),
        ])
        #expect(RowHover.forecast(none, E.clock)?.notes == ["no lockout forecast yet: not enough readings"])
    }

    @Test func hoverPerAccountValuesFreshnessAndBlocks() {
        let hover = RowHover(row: E.e2.rows[0], clock: E.clock)
        let five = hover.sections[0]
        #expect(hover.subtitle == "3 seats · updated 2m ago")
        #expect(five.title == "5-hour")
        #expect(five.meta == "38% usable · 55% raw quota")
        #expect(five.lines.map(\.label) == ["claude-1", "claude-2", "claude-3"])
        #expect(five.lines.map(\.value) == ["80%", "Blocked", "35%"])
        #expect(five.lines.map(\.valueTone) == [.normal, .warning, .normal])
        #expect(five.lines.map(\.swatch) == [.solid(0), .hollow(1), .solid(2)])
        #expect(five.lines[1].warning)
        #expect(five.lines[1].detail.contains("weekly limit until Thu 09:00 (50% raw)"))
        #expect(five.lines[2].detail.contains("resets 14:10"))
        #expect(five.lines[2].detail.contains("read 2m ago"))
        let weekly = hover.sections[1]
        #expect(weekly.title == "Weekly")
        #expect(weekly.meta == "23% left · 50% of week left")
        // An empty seat's value is red.
        #expect(weekly.lines[1].value == "0%")
        #expect(weekly.lines[1].valueTone == .error)
    }

    @Test func staleUnknownAccountDoesNotMarkTheNumber() {
        // One known account read 2m ago, one unknown whose previous reading is old (T3
        // marks it stale). The number isn't stale; the unknown's hover line warns.
        let g = WindowGauge(
            window: .fiveHour, known: 1, total: 2,
            quota: PercentRange(lower: 40, upper: 90), usable: PercentRange(lower: 40, upper: 90),
            bars: [E.bar("codex-1", 0, 80)], nextRefill: nil, allFull: false, pace: nil,
            accounts: [E.detail("codex-1", 80),
                       AccountDetail(alias: "codex-2", email: nil, remaining: nil,
                                     previous: .init(value: 60, observedAt: E.at("11:50")),
                                     resetsAt: nil, observedAt: nil, stale: true, usable: true,
                                     blockedReason: nil)])
        #expect(!DropdownText.isStale(g))
        #expect(DropdownText.oldestReading(g) == E.at("13:18"))
        let section = RowHover.window(g, name: "5-hour", E.clock)
        #expect(section.meta == "40-90% usable (1 of 2 known)")
        let lines = section.lines
        #expect(lines[0].warning == false)
        #expect(lines[1].label == "codex-2")
        #expect(lines[1].warning == true)
        #expect(lines[1].detail == "was 60% 1h 30m ago · stale")
    }

    @Test func staleAccountsAreMarked() {
        let claude = E.longAux.row(.claude)!
        #expect(DropdownText.isStale(claude.fiveHour))
        #expect(DropdownText.oldestReading(claude.fiveHour) == E.at("11:15"))
        let hover = RowHover(row: claude, clock: E.clock)
        #expect(hover.subtitle == "3 seats · stale 2h 05m ago")
        let line = hover.sections[0].lines[0]
        #expect(line.warning)
        #expect(line.detail.hasSuffix("read 2h 05m ago · stale"))
    }

    // MARK: sources

    @Test func sourceStates() {
        let c = E.clock
        #expect(DropdownText.sourceStatus(.ok(at: E.at("13:17")), c).text == "cliproxy: updated 3m ago")
        let auth = DropdownText.sourceStatus(.authStopped(.unauthorized), c)
        #expect(auth.text == "cliproxy: unauthorized, polling stopped. Fix it in Setup.")
        #expect(auth.severity == .error)
        let failing = DropdownText.sourceStatus(.failing(.unreachable, since: E.at("13:02")), c)
        #expect(failing.text == "cliproxy: unreachable since 13:02, retrying")
        #expect(failing.severity == .warning)
        #expect(DropdownText.sourceStatus(.notConfigured, c).text == "cliproxy: not configured")
    }

    @Test func durationsAndClock() {
        #expect(DropdownText.duration(minutes: 40) == "40m")
        #expect(DropdownText.duration(minutes: 65) == "1h 05m")
        #expect(DropdownText.duration(minutes: 300) == "5h")
        #expect(DropdownText.duration(minutes: 10080) == "7d")
        #expect(DropdownText.windowLength(5400) == "1h 30m window")
        #expect(DropdownText.age(E.at("13:19"), now: E.at("13:19").addingTimeInterval(30)) == "just now")
        #expect(DropdownText.clock(E.at("14:10"), E.clock) == "14:10")
        #expect(DropdownText.clock(E.at("09:00", day: 26), E.clock) == "Thu 09:00")
    }
}
