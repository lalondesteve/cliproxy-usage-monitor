import SwiftUI
import UsageCore

/// What one meter's pool bar shows (plan.md "Gauge design": the pool bar with
/// per-account ticks). Percentages are on the 0-100 scale.
struct PoolBar: Equatable, Sendable {
    enum Tone: Equatable, Sendable { case healthy, stale, low }

    /// The printed pool share: solid fill from 0 to `lower`, hatched from `lower` to
    /// `upper` while some seats are unknown (Pool rule 3).
    var lower: Double
    var upper: Double
    /// No seat has a reading: the whole track is hatched and nothing is filled.
    var allUnknown: Bool = false
    var tone: Tone = .healthy
    /// One tick per known seat; empty for single-account meters.
    var seats: [GaugeBar] = []
    /// Weekly only, expected remaining share 0...1. nil hides the caret.
    var pace: Double? = nil

    /// A track with nothing on it: no gauge, or no enabled seat.
    static let empty = PoolBar(lower: 0, upper: 0)

    /// At or under this usable share, the fill turns to the low tone.
    static let lowThreshold: Double = 15
}

/// The pool bar laid out at a given width, in points from the bar's left edge.
struct PoolBarLayout: Equatable, Sendable {
    struct Tick: Equatable, Sendable {
        let alias: String
        let colorIndex: Int
        /// The seat's own position before collisions were spread.
        let nominalX: CGFloat
        /// Where the tick's center is drawn.
        let centerX: CGFloat
        /// A blocked seat (`greyed`): outlined in its color, at 0.
        let hollow: Bool

        var width: CGFloat { hollow ? PoolBarLayout.hollowTickWidth : PoolBarLayout.tickWidth }
        var minX: CGFloat { centerX - width / 2 }
        var maxX: CGFloat { centerX + width / 2 }
    }

    let fillMaxX: CGFloat
    /// The unknown span of a partly known pool.
    let hatch: ClosedRange<CGFloat>?
    let allUnknown: Bool
    let tone: PoolBar.Tone
    let ticks: [Tick]
    let paceX: CGFloat?

    static let tickWidth: CGFloat = 2.5
    static let hollowTickWidth: CGFloat = 4.5
    static let hollowStroke: CGFloat = 1.25
    /// Centers of spread ticks are this far apart: a tick, its halo and a hair of gap.
    static let tickSpacing: CGFloat = 5
    /// Ticks whose seats are within this many percentage points form one cluster.
    static let collisionPercent: Double = 2.2
}

func poolBarLayout(_ bar: PoolBar, width: CGFloat) -> PoolBarLayout {
    func x(_ percent: Double) -> CGFloat { width * CGFloat(min(max(percent, 0), 100)) / 100 }
    let lower = bar.allUnknown ? 0 : x(bar.lower)
    let upper = bar.allUnknown ? 0 : x(bar.upper)
    return PoolBarLayout(
        fillMaxX: lower,
        hatch: upper > lower ? lower...upper : nil,
        allUnknown: bar.allUnknown,
        tone: bar.tone,
        ticks: bar.allUnknown ? [] : seatTicks(bar.seats, width: width),
        paceX: bar.pace.map { width * CGFloat(min(max($0, 0), 1)) })
}

/// One tick per seat at its remaining %, a blocked seat (`greyed`: Pool rule 4 counts
/// it as 0 in the usable share) hollow at 0. Seats within `collisionPercent` of each
/// other are spread side by side around their mean, `tickSpacing` apart, and every
/// cluster is kept inside `[0, width]`; clusters that then touch merge and spread
/// again, so no tick ever hides another. Returned left to right; equal positions keep
/// color-index order.
func seatTicks(_ seats: [GaugeBar], width: CGFloat) -> [PoolBarLayout.Tick] {
    struct Seat {
        let bar: GaugeBar
        let percent: Double
        let x: CGFloat
    }
    let sorted = seats.enumerated()
        .map { i, bar -> (Int, Seat) in
            let p = bar.greyed ? 0 : min(max(bar.remaining, 0), 100)
            return (i, Seat(bar: bar, percent: p, x: width * CGFloat(p) / 100))
        }
        .sorted { a, b in
            if a.1.percent != b.1.percent { return a.1.percent < b.1.percent }
            if a.1.bar.colorIndex != b.1.bar.colorIndex { return a.1.bar.colorIndex < b.1.bar.colorIndex }
            return a.0 < b.0
        }
        .map(\.1)

    var clusters: [[Seat]] = []
    for seat in sorted {
        if let first = clusters.last?.first,
           seat.percent - first.percent <= PoolBarLayout.collisionPercent {
            clusters[clusters.count - 1].append(seat)
        } else {
            clusters.append([seat])
        }
    }

    let spacing = PoolBarLayout.tickSpacing
    let edge = PoolBarLayout.hollowTickWidth / 2
    func centers(_ c: [Seat]) -> [CGFloat] {
        let n = CGFloat(c.count)
        let mean = c.map(\.x).reduce(0, +) / n
        let span = (n - 1) * spacing
        let first = min(max(mean - span / 2, edge), max(width - edge - span, edge))
        return c.indices.map { first + CGFloat($0) * spacing }
    }

    // Merge neighbours whose spread ticks would sit closer than `spacing`.
    var placed = clusters.map { ($0, centers($0)) }
    var i = 1
    while i < placed.count {
        if let prev = placed[i - 1].1.last, let next = placed[i].1.first, next - prev < spacing {
            let merged = placed[i - 1].0 + placed[i].0
            placed[i - 1] = (merged, centers(merged))
            placed.remove(at: i)
            i = max(1, i - 1)
        } else {
            i += 1
        }
    }

    return placed.flatMap { seats, xs in
        zip(seats, xs).map { s, cx in
            PoolBarLayout.Tick(alias: s.bar.alias, colorIndex: s.bar.colorIndex, nominalX: s.x,
                               centerX: cx, hollow: s.bar.greyed)
        }
    }
}

/// The pool bar: a flat 10 pt bar in a 16 pt shell, ticks standing 3 pt above and
/// below it, and (weekly) a pace caret above the shell. The caret draws into the
/// 5 pt above the view's frame, so rows keep a 16 pt height.
struct PoolBarView: View {
    let bar: PoolBar
    let palette: DropdownPalette

    nonisolated static let height: CGFloat = 16
    nonisolated static let barHeight: CGFloat = 10
    nonisolated static let caretZone: CGFloat = 5
    nonisolated static let cornerRadius: CGFloat = 2

    var body: some View {
        Canvas { context, size in
            draw(&context, width: size.width)
        }
        .frame(height: Self.height + Self.caretZone)
        .padding(.top, -Self.caretZone)
        .accessibilityElement()
        .accessibilityLabel(accessibilityText)
    }

    private func draw(_ context: inout GraphicsContext, width: CGFloat) {
        let layout = poolBarLayout(bar, width: width)
        let top = Self.caretZone
        let track = CGRect(x: 0, y: top + (Self.height - Self.barHeight) / 2, width: width,
                           height: Self.barHeight)
        let trackPath = Path(roundedRect: track, cornerRadius: Self.cornerRadius)
        context.fill(trackPath, with: .color(palette.track))

        var inside = context
        inside.clip(to: trackPath)
        if layout.allUnknown {
            hatch(&inside, track, color: palette.unknownHatch)
        } else {
            if layout.fillMaxX > 0 {
                inside.fill(Path(CGRect(x: 0, y: track.minY, width: layout.fillMaxX, height: track.height)),
                            with: .color(palette.fill(layout.tone)))
            }
            if let h = layout.hatch {
                let rect = CGRect(x: h.lowerBound, y: track.minY, width: h.upperBound - h.lowerBound,
                                  height: track.height)
                hatch(&inside, rect, color: palette.rangeHatch)
                inside.fill(Path(CGRect(x: rect.maxX - 1, y: rect.minY, width: 1, height: rect.height)),
                            with: .color(palette.rangeEdge))
            }
        }

        for tick in layout.ticks {
            let rect = CGRect(x: tick.minX, y: top, width: tick.width, height: Self.height)
            context.fill(Path(roundedRect: rect.insetBy(dx: -1, dy: -1), cornerRadius: 1),
                         with: .color(palette.tickHalo))
            let color = palette.fill(.series(tick.colorIndex))
            context.fill(Path(roundedRect: rect, cornerRadius: 0.5), with: .color(color))
            if tick.hollow {
                let s = PoolBarLayout.hollowStroke
                context.fill(Path(rect.insetBy(dx: s, dy: s)), with: .color(palette.surface))
            }
        }

        if let x = layout.paceX {
            let half: CGFloat = 3.5
            let cx = min(max(x, half), width - half)
            var caret = Path()
            caret.move(to: CGPoint(x: cx - half, y: 0))
            caret.addLine(to: CGPoint(x: cx + half, y: 0))
            caret.addLine(to: CGPoint(x: cx, y: top - 0.5))
            caret.closeSubpath()
            context.fill(caret, with: .color(palette.paceCaret))
        }
    }

    /// Diagonal stripes, 2 pt wide, 5 pt apart across the stripes.
    private func hatch(_ context: inout GraphicsContext, _ rect: CGRect, color: Color) {
        guard rect.width > 0 else { return }
        var region = context
        region.clip(to: Path(rect))
        let step: CGFloat = 5 * 2.squareRoot()
        var stripes = Path()
        var x = rect.minX - rect.height
        while x < rect.maxX + rect.height {
            stripes.move(to: CGPoint(x: x, y: rect.maxY))
            stripes.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
            x += step
        }
        region.stroke(stripes, with: .color(color), lineWidth: 2)
    }

    private var accessibilityText: String {
        if bar.allUnknown { return "unknown" }
        let pool = DropdownText.percent(PercentRange(lower: bar.lower, upper: bar.upper))
        let seats = bar.seats.map { s in
            s.greyed ? "\(s.alias) blocked" : "\(s.alias) \(DropdownText.percent(s.remaining))"
        }
        return ([pool] + seats).joined(separator: ", ")
    }
}
