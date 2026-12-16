import SwiftUI

/// How a seat's swatch or tick is colored.
enum BarStyle: Equatable, Sendable {
    /// The account's own color (`GaugeBar.colorIndex`).
    case series(Int)
}

/// The dropdown's tones, one set per color scheme, from the pool-bar proposal the user
/// approved (2026-12-16). The account colors are the user's four (2026-11-23), the same
/// in both schemes. Resolved from the SwiftUI color scheme rather than dynamic NSColors,
/// so offscreen renders get the same colors as the popover.
struct DropdownPalette: Sendable {
    let surface: Color
    let textPrimary: Color
    let textSecondary: Color
    let textMuted: Color
    /// The empty part of the pool bar.
    let track: Color
    /// The pool share: healthy, low (usable at or under 15%, or a lockout within the
    /// hour). Stale is `fill` at `staleOpacity`.
    let fill: Color
    let fillLow: Color
    let staleOpacity: Double
    /// Hatching: `rangeHatch` over the unknown part of a partly known pool (with a
    /// `rangeEdge` line at its upper end), `unknownHatch` over a pool with no reading.
    let rangeHatch: Color
    let rangeEdge: Color
    let unknownHatch: Color
    /// The 1 pt ring around each seat tick, so a blue tick stays crisp on the blue fill.
    let tickHalo: Color
    let paceCaret: Color
    let divider: Color
    /// Behind a provider section while the pointer is on it.
    let hoverBackground: Color
    let ok: Color
    let warning: Color
    let error: Color
    /// Pill backgrounds for `ok`, `warning`, `error` and muted badges.
    let okBackground: Color
    let warningBackground: Color
    let errorBackground: Color
    let mutedBackground: Color
    /// Orange, blue, green, purple. Higher indexes get derived colors
    /// (`seriesColor`), so two accounts never share one.
    let series: [Color]
    /// Saturation and brightness for derived colors, close to the palette's own.
    let derivedSaturation: Double
    let derivedBrightness: Double

    static let light = DropdownPalette(
        surface: hex(0xFCFCFB), textPrimary: hex(0x111110), textSecondary: hex(0x52514E),
        textMuted: hex(0x7C7B75), track: hex(0xE6E5E0),
        fill: hex(0x4C6FA8), fillLow: hex(0xB86A35), staleOpacity: 0.42,
        rangeHatch: hex(0x4C6FA8).opacity(0.22), rangeEdge: hex(0x6EA1F7).opacity(0.35),
        unknownHatch: .black.opacity(0.13),
        tickHalo: hex(0xFCFCFB), paceCaret: hex(0x32312F),
        divider: .black.opacity(0.08), hoverBackground: .black.opacity(0.032),
        ok: hex(0x1E8747), warning: hex(0xB35E00), error: hex(0xC4302B),
        okBackground: hex(0x1E8747).opacity(0.10), warningBackground: hex(0xB35E00).opacity(0.11),
        errorBackground: hex(0xC4302B).opacity(0.11), mutedBackground: .black.opacity(0.055),
        series: accountColors,
        derivedSaturation: 0.78, derivedBrightness: 0.80
    )

    static let dark = DropdownPalette(
        surface: hex(0x1C1C1B), textPrimary: hex(0xF1F0EC), textSecondary: hex(0xBAB8AE),
        textMuted: hex(0x84837B), track: hex(0x2B2B29),
        fill: hex(0x4F6A98), fillLow: hex(0x9A5B38), staleOpacity: 0.45,
        rangeHatch: hex(0x4F6A98).opacity(0.26), rangeEdge: hex(0x6EA1F7).opacity(0.35),
        unknownHatch: .white.opacity(0.14),
        tickHalo: hex(0x1C1C1B), paceCaret: hex(0xDEDDD6),
        divider: .white.opacity(0.08), hoverBackground: .white.opacity(0.045),
        ok: hex(0x5EC27A), warning: hex(0xE5A33D), error: hex(0xEF6B64),
        okBackground: hex(0x5EC27A).opacity(0.13), warningBackground: hex(0xE5A33D).opacity(0.14),
        errorBackground: hex(0xEF6B64).opacity(0.15), mutedBackground: .white.opacity(0.07),
        series: accountColors,
        derivedSaturation: 0.72, derivedBrightness: 0.86
    )

    static let accountColors = [hex(0xFF9E64), hex(0x7AA2F7), hex(0x9ECE6A), hex(0xBB9AF7)]

    static func forScheme(_ scheme: ColorScheme) -> DropdownPalette {
        scheme == .dark ? dark : light
    }

    func fill(_ style: BarStyle) -> Color {
        switch style {
        case .series(let index): seriesColor(index)
        }
    }

    /// The pool bar's fill for `tone`.
    func fill(_ tone: PoolBar.Tone) -> Color {
        switch tone {
        case .healthy: fill
        case .stale: fill.opacity(staleOpacity)
        case .low: fillLow
        }
    }

    func text(_ tone: Tone) -> Color {
        switch tone {
        case .normal: textPrimary
        case .muted: textMuted
        case .ok: ok
        case .warning: warning
        case .error: error
        }
    }

    func badgeBackground(_ tone: Tone) -> Color {
        switch tone {
        case .ok: okBackground
        case .warning: warningBackground
        case .error: errorBackground
        case .normal, .muted: mutedBackground
        }
    }

    /// The store hands out color indexes 0, 1, 2, ... per provider and never reuses
    /// them, so indexes past the palette keep growing with account turnover. Those
    /// step the hue by the golden angle from 100 degrees (between the palette's green
    /// and amber), alternating saturation so a hue near a palette color still reads
    /// differently. Same index, same color.
    func seriesColor(_ index: Int) -> Color {
        if index >= 0, index < series.count { return series[index] }
        let k = index < 0 ? series.count - 1 - index : index - series.count
        let hue = (100 + 137.507_764 * Double(k)).truncatingRemainder(dividingBy: 360) / 360
        let saturation = k % 2 == 0 ? derivedSaturation : derivedSaturation * 0.6
        return Color(hue: hue, saturation: saturation, brightness: derivedBrightness)
    }

    private static func hex(_ v: UInt32) -> Color {
        Color(.sRGB,
              red: Double((v >> 16) & 0xFF) / 255,
              green: Double((v >> 8) & 0xFF) / 255,
              blue: Double(v & 0xFF) / 255)
    }
}

/// The semantic color of a piece of text or a badge.
enum Tone: Equatable, Sendable {
    case normal, muted, ok, warning, error
}
