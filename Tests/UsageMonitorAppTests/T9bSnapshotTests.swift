import AppKit
import Foundation
import SwiftUI
import Testing
import UsageCore
@testable import UsageMonitorApp

/// Renders the dropdown for the worked examples and the pool-bar scenarios (plus hover
/// cards) to build/review/T9b/ for the user to compare with the approved pool-bar
/// proposal. Light is `<name>.png`, dark `<name>-dark.png`.
@Suite("T9b snapshots")
@MainActor
struct T9bSnapshotTests {
    typealias E = T9bExamples

    static let outputDir = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("build/review/T9b")

    static let schemes: [(ColorScheme, String)] = [(.light, ""), (.dark, "-dark")]

    private func write(_ data: Data?, _ name: String) throws -> NSBitmapImageRep {
        let data = try #require(data, "no PNG for \(name)")
        try FileManager.default.createDirectory(at: Self.outputDir, withIntermediateDirectories: true)
        try data.write(to: Self.outputDir.appendingPathComponent("\(name).png"))
        return try #require(NSBitmapImageRep(data: data))
    }

    @Test(arguments: [("E1", E.e1), ("E2", E.e2), ("E3", E.e3), ("E4", E.e4), ("all", E.all),
                      ("long-aux", E.longAux), ("tied", E.tied), ("cooling", E.cooling),
                      ("critical", E.critical), ("antigravity", E.withAntigravity),
                      ("antigravity-login", E.antigravityOnly)])
    func rendersDropdown(name: String, model: DashboardModel) throws {
        for (scheme, suffix) in Self.schemes {
            let rep = try write(DropdownSnapshot.png(model, clock: E.clock, scheme: scheme), name + suffix)
            // 2x of the popover width, and not blank: the surface color plus ink.
            #expect(rep.pixelsWide == Int(DropdownLayout.width * 2))
            #expect(rep.pixelsHigh > 100)
            #expect(distinctColors(rep) > 4)
        }
    }

    @Test func antigravityAddsASection() throws {
        // The same Claude and Codex rows, with and without Antigravity under them.
        let without = DashboardModel(generatedAt: E.now, rows: E.withAntigravity.rows,
                                     sources: E.withAntigravity.sources)
        let pngA = try #require(DropdownSnapshot.png(without, clock: E.clock, scheme: .light))
        let pngB = try #require(DropdownSnapshot.png(E.withAntigravity, clock: E.clock, scheme: .light))
        let a = try #require(NSBitmapImageRep(data: pngA))
        let b = try #require(NSBitmapImageRep(data: pngB))
        #expect(b.pixelsHigh > a.pixelsHigh + 2 * 4 * Int(PoolBarView.height))
    }

    @Test func rendersHoverCards() throws {
        let cards: [(String, RowHover)] = [
            ("E2-hover", RowHover(row: E.e2.rows[0], clock: E.clock)),
            ("E8-hover", RowHover(row: E.e8Codex, clock: E.clock)),
            ("long-aux-hover", RowHover(row: E.longAux.rows[0], clock: E.clock)),
            ("critical-hover", RowHover(row: E.critical.rows[0], clock: E.clock)),
            ("antigravity-hover", RowHover(antigravity: E.antigravityUsage, clock: E.clock)),
            ("antigravity-login-hover", RowHover(antigravity: E.antigravityLogin, clock: E.clock)),
        ]
        for (name, hover) in cards {
            for (scheme, suffix) in Self.schemes {
                let rep = try write(DropdownSnapshot.hoverPNG(hover, scheme: scheme), name + suffix)
                #expect(rep.pixelsWide > 200)
                #expect(distinctColors(rep) > 4)
            }
        }
    }

    // MARK: pool bar pixels

    /// A pool bar rendered 200 pt wide at 2x on the surface color, with room above it
    /// for the pace caret, so pixels can be sampled in points.
    @MainActor
    struct Render {
        nonisolated static let width: CGFloat = 200
        /// Room above the bar's frame for the caret.
        nonisolated static let top: CGFloat = PoolBarView.caretZone + 1
        let rep: NSBitmapImageRep
        let palette: DropdownPalette

        init(_ bar: PoolBar, scheme: ColorScheme = .light) throws {
            palette = DropdownPalette.forScheme(scheme)
            let view = PoolBarView(bar: bar, palette: palette)
                .frame(width: Self.width)
                .padding(.top, Self.top)
                .background(palette.surface)
            let png = try #require(DropdownSnapshot.png(view, scheme: scheme, scale: 2))
            rep = try #require(NSBitmapImageRep(data: png))
        }

        /// The middle of the bar, and a row inside the ticks but above the bar.
        nonisolated static let barY = top + PoolBarView.height / 2
        nonisolated static let aboveBarY = top + 1.5
        nonisolated static let caretY = top - PoolBarView.caretZone + 1.5

        /// The raw samples at a point: the PNG is tagged sRGB, so they are sRGB values.
        /// (`colorAt` color-matches on read and shifts them.)
        func color(_ x: CGFloat, _ y: CGFloat = barY) -> NSColor {
            let k = CGFloat(rep.pixelsWide) / Self.width
            var p = [Int](repeating: 0, count: 4)
            rep.getPixel(&p, atX: Int(x * k), y: Int(y * k))
            return NSColor(srgbRed: CGFloat(p[0]) / 255, green: CGFloat(p[1]) / 255, blue: CGFloat(p[2]) / 255,
                           alpha: 1)
        }

        func matches(_ x: CGFloat, y: CGFloat = barY, _ want: Color, tolerance: CGFloat = 0.03) -> Bool {
            close(color(x, y), want, tolerance)
        }
    }

    static func rgb(_ c: Color) -> NSColor { NSColor(c).usingColorSpace(.sRGB)! }

    static func blend(_ top: Color, over bottom: Color, alpha: CGFloat) -> NSColor {
        let (t, b) = (rgb(top), rgb(bottom))
        return NSColor(srgbRed: t.redComponent * alpha + b.redComponent * (1 - alpha),
                       green: t.greenComponent * alpha + b.greenComponent * (1 - alpha),
                       blue: t.blueComponent * alpha + b.blueComponent * (1 - alpha), alpha: 1)
    }

    @Test func poolBarFillTicksAndHalo() throws {
        // E2 5h: usable 38% -> fill to 76.7 pt; claude-3 at 70, claude-1 at 160, claude-2
        // blocked: hollow at 0.
        let bar = try #require(DropdownSection(row: E.e2.rows[0], clock: E.clock).meter("5h")).bar
        let r = try Render(bar)
        let p = r.palette
        #expect(r.matches(40, p.fill))
        #expect(r.matches(110, p.track))
        #expect(r.matches(70, p.series[2]))
        #expect(r.matches(70, y: Render.aboveBarY, p.series[2]))     // the tick stands above the bar
        #expect(r.matches(71.75, p.tickHalo))                     // its 1 pt halo
        #expect(r.matches(160, p.series[0]))
        #expect(r.matches(185, p.track))
        // The hollow tick: its color on the outline, the surface inside.
        #expect(r.matches(0.5, p.series[1]))
        #expect(r.matches(PoolBarLayout.hollowTickWidth / 2, p.surface))
        #expect(r.matches(PoolBarLayout.hollowTickWidth - 0.5, p.series[1]))
        // No pace caret on a 5h bar.
        #expect(r.matches(100, y: Render.caretY, p.surface))
    }

    @Test func collidingTicksAllShow() throws {
        // E4: three seats at 100 spread leftwards from the right edge.
        let bar = try #require(DropdownSection(row: E.e4.rows[0], clock: E.clock).meter("5h")).bar
        let r = try Render(bar)
        let ticks = poolBarLayout(bar, width: Render.width).ticks
        #expect(ticks.count == 3)
        for (tick, color) in zip(ticks, r.palette.series) {
            #expect(r.matches(tick.centerX, y: Render.aboveBarY, color))
            #expect(r.matches(tick.centerX, color))
        }
        // Between two ticks, above the bar: the halo/surface, not a tick color.
        let gap = (ticks[0].centerX + ticks[1].centerX) / 2
        #expect(r.matches(gap, y: Render.aboveBarY, r.palette.surface))
    }

    @Test func weeklyPaceCaretSitsAboveTheBar() throws {
        // E2 weekly: 23% left, pace 50%: the caret is above x = 100, the bar under it
        // is plain track.
        let bar = try #require(DropdownSection(row: E.e2.rows[0], clock: E.clock).meter("Weekly")).bar
        for scheme in [ColorScheme.light, .dark] {
            let r = try Render(bar, scheme: scheme)
            #expect(r.matches(100, y: Render.caretY, r.palette.paceCaret, tolerance: 0.06))
            #expect(r.matches(100, r.palette.track))
            #expect(r.matches(20, r.palette.fill))
        }
    }

    @Test func partlyUnknownRangeIsHatched() throws {
        // E1: solid to 41% (82 pt), hatched to 74% (148.7 pt), plain track after.
        let bar = try #require(DropdownSection(row: E.e1.rows[0], clock: E.clock).meter("5h")).bar
        let r = try Render(bar)
        #expect(r.matches(40, r.palette.fill))
        #expect(r.matches(175, r.palette.track))
        // Across the hatch (away from the ticks at 106 and 140): track and stripes, never
        // the solid fill.
        let xs = stride(from: CGFloat(86), to: 100, by: 0.5) .map { r.color($0) }
        let track = Self.rgb(r.palette.track)
        #expect(xs.contains { !close($0, track, 0.02) })
        #expect(xs.contains { close($0, track, 0.02) })
        #expect(!xs.contains { close($0, Self.rgb(r.palette.fill), 0.05) })
    }

    @Test func noReadingHatchesTheWholeTrack() throws {
        let bar = try #require(DropdownSection(row: E.e8Codex, clock: E.clock).meter("5h")).bar
        let r = try Render(bar)
        let xs = stride(from: CGFloat(4), to: 196, by: 0.5).map { r.color($0) }
        let track = Self.rgb(r.palette.track)
        #expect(xs.contains { !close($0, track, 0.02) })
        #expect(xs.contains { close($0, track, 0.02) })
        #expect(!xs.contains { close($0, Self.rgb(r.palette.fill), 0.05) })
    }

    @Test func fillTones() throws {
        // Low: the critical 5h (12%) in the warm tone. Stale: the fill dimmed over the track.
        let low = try Render(try #require(DropdownSection(row: E.critical.rows[0], clock: E.clock).meter("5h")).bar)
        #expect(low.matches(18, low.palette.fillLow))             // right of the two ticks at 0
        let staleBar = PoolBar(lower: 50, upper: 50, tone: .stale)
        for scheme in [ColorScheme.light, .dark] {
            let r = try Render(staleBar, scheme: scheme)
            let want = Self.blend(r.palette.fill, over: r.palette.track, alpha: r.palette.staleOpacity)
            #expect(close(r.color(50), want, 0.03))
        }
    }

    private func distinctColors(_ rep: NSBitmapImageRep) -> Int {
        var seen = Set<UInt32>()
        let step = max(1, rep.pixelsWide / 60)
        for y in stride(from: 0, to: rep.pixelsHigh, by: step) {
            for x in stride(from: 0, to: rep.pixelsWide, by: step) {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                let key = UInt32(c.redComponent * 31) << 10 | UInt32(c.greenComponent * 31) << 5
                    | UInt32(c.blueComponent * 31)
                seen.insert(key)
                if seen.count > 50 { return seen.count }
            }
        }
        return seen.count
    }
}

private func close(_ a: NSColor, _ b: NSColor, _ tolerance: CGFloat) -> Bool {
    abs(a.redComponent - b.redComponent) < tolerance
        && abs(a.greenComponent - b.greenComponent) < tolerance
        && abs(a.blueComponent - b.blueComponent) < tolerance
}

private func close(_ a: NSColor, _ b: Color, _ tolerance: CGFloat) -> Bool {
    close(a, NSColor(b).usingColorSpace(.sRGB)!, tolerance)
}
