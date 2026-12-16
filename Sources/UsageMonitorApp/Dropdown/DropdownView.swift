import SwiftUI
import UsageCore

/// The panel's grid: a 48 pt label, the flexible bar and a 54 pt headline, 8 pt apart.
/// Subtitles under a bar line up with the bar.
enum DropdownLayout {
    static let width: CGFloat = 372
    static let padding: CGFloat = 14
    static let labelWidth: CGFloat = 48
    static let numberWidth: CGFloat = 54
    static let gap: CGFloat = 8
    static var barInset: CGFloat { labelWidth + gap }
    /// A section's hover highlight reaches this far past the content on each side.
    static let sectionInset: CGFloat = 8
}

/// The dropdown's content: a caption, one section per provider, and the freshness
/// footer. Renders only what `DashboardModel` says; no fetching. Per-seat detail lives
/// in each section's hover card.
struct DropdownView: View {
    let model: DashboardModel?
    let clock: DropdownClock
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = DropdownPalette.forScheme(scheme)
        let sections = model.map { DropdownSection.all($0, clock: clock) } ?? []
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Subscriptions")
                Spacer()
                Text("% remaining")
            }
            .font(.system(size: 10, weight: .semibold))
            .textCase(.uppercase)
            .kerning(0.4)
            .foregroundStyle(palette.textMuted)
            .padding(.bottom, -4)

            if sections.isEmpty {
                Text(model == nil ? "Loading…" : "No data yet")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.textSecondary)
            }
            ForEach(Array(sections.enumerated()), id: \.element.id) { i, section in
                if i > 0 { DividerLine(palette: palette).padding(.vertical, -2) }
                SectionView(section: section)
            }
            if let model, !sections.isEmpty || DropdownFooter.problem(in: model) != nil {
                FooterView(footer: DropdownFooter(model: model, clock: clock), palette: palette)
            }
        }
        .padding(DropdownLayout.padding)
        .frame(width: DropdownLayout.width, alignment: .leading)
    }
}

private struct DividerLine: View {
    let palette: DropdownPalette
    var body: some View { Rectangle().fill(palette.divider).frame(height: 1) }
}

/// One provider: name, seat count and status badge, then its meters. Hovering shows the
/// per-seat card.
struct SectionView: View {
    let section: DropdownSection
    @State private var hovering = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = DropdownPalette.forScheme(scheme)
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .center, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(section.name)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                    Text(section.meta)
                        .font(.system(size: 11))
                        .foregroundStyle(palette.textMuted)
                }
                Spacer(minLength: 8)
                BadgeView(badge: section.badge, palette: palette)
            }
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(section.items.enumerated()), id: \.offset) { _, item in
                    switch item {
                    case .meter(let m): MeterView(meter: m, palette: palette)
                    case .caption(let text):
                        Text(text)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(palette.textMuted)
                            .padding(.top, 2)
                    }
                }
            }
        }
        .padding(.horizontal, DropdownLayout.sectionInset)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 8).fill(hovering ? palette.hoverBackground : .clear))
        .padding(.horizontal, -DropdownLayout.sectionInset)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .popover(isPresented: $hovering, arrowEdge: .leading) {
            RowHoverView(hover: section.hover).environment(\.colorScheme, scheme)
        }
    }
}

struct BadgeView: View {
    let badge: Badge
    let palette: DropdownPalette

    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(palette.text(badge.tone)).frame(width: 5, height: 5)
            Text(badge.text)
                .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                .lineLimit(1)
        }
        .foregroundStyle(palette.text(badge.tone))
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(Capsule().fill(palette.badgeBackground(badge.tone)))
        .fixedSize()
    }
}

struct MeterView: View {
    let meter: Meter
    let palette: DropdownPalette

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: DropdownLayout.gap) {
                Text(meter.label)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(palette.textSecondary)
                    .frame(width: DropdownLayout.labelWidth, alignment: .leading)
                PoolBarView(bar: meter.bar, palette: palette)
                Text(meter.value)
                    .font(meter.valueTone == .muted
                        ? .system(size: 11.5, weight: .medium)
                        : .system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(palette.text(meter.valueTone == .normal ? .normal : meter.valueTone))
                    .lineLimit(1)
                    .fixedSize()
                    .frame(width: DropdownLayout.numberWidth, alignment: .trailing)
            }
            if !meter.left.isEmpty || meter.right != nil {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if let left = spans(meter.left) {
                        left.fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 6)
                    if let right = meter.right {
                        Text(right).lineLimit(1).fixedSize().layoutPriority(1)
                    }
                }
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(palette.textMuted)
                .padding(.leading, DropdownLayout.barInset)
            }
        }
    }

    private func spans(_ spans: [Span]) -> Text? {
        guard let first = spans.first else { return nil }
        func text(_ s: Span) -> Text {
            s.tone == .muted ? Text(s.text)
                : Text(s.text).foregroundStyle(palette.text(s.tone)).fontWeight(.medium)
        }
        return spans.dropFirst().reduce(text(first)) { $0 + Text(" · ") + text($1) }
    }
}

/// "All sources synced · Updated 2m ago", or the source in trouble on the left.
struct FooterView: View {
    let footer: DropdownFooter
    let palette: DropdownPalette

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            DividerLine(palette: palette)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(footer.left)
                    .fontWeight(footer.tone == .muted ? .regular : .medium)
                    .foregroundStyle(palette.text(footer.tone))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                if let right = footer.right {
                    Text(right).lineLimit(1).fixedSize().layoutPriority(1)
                        .foregroundStyle(palette.textMuted)
                }
            }
            .font(.system(size: 11).monospacedDigit())
        }
    }
}

/// The hover card for a section: one grid so the swatch, alias, value and detail
/// columns line up across every window.
struct RowHoverView: View {
    let hover: RowHover
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = DropdownPalette.forScheme(scheme)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(hover.title).font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.textPrimary)
                Spacer(minLength: 0)
                Text(hover.subtitle).font(.system(size: 11))
                    .foregroundStyle(palette.textMuted)
            }
            Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 4) {
                ForEach(Array(hover.sections.enumerated()), id: \.offset) { i, section in
                    if i > 0 {
                        DividerLine(palette: palette).gridCellUnsizedAxes(.horizontal).padding(.vertical, 3)
                    }
                    GridRow {
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(section.title).font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(palette.textSecondary)
                            Spacer(minLength: 0)
                            Text(section.meta).font(.system(size: 11))
                                .foregroundStyle(palette.textMuted)
                        }
                        .gridCellColumns(4)
                    }
                    ForEach(Array(section.lines.enumerated()), id: \.offset) { _, line in
                        GridRow(alignment: .firstTextBaseline) {
                            swatch(line.swatch, palette: palette)
                            Text(line.label).fontWeight(.medium).foregroundStyle(palette.textPrimary)
                            Text(line.value)
                                .fontWeight(line.valueTone == .muted ? .regular : .semibold)
                                .foregroundStyle(palette.text(line.valueTone))
                                .gridColumnAlignment(.trailing)
                            Text(line.detail)
                                .font(.system(size: 10.5).monospacedDigit())
                                .foregroundStyle(line.warning ? palette.warning : palette.textMuted)
                        }
                    }
                    ForEach(Array(section.notes.enumerated()), id: \.offset) { _, note in
                        GridRow {
                            Text(note).foregroundStyle(palette.textMuted).gridCellColumns(4)
                        }
                    }
                }
            }
            .font(.system(size: 11).monospacedDigit())
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .fixedSize()
    }

    @ViewBuilder
    private func swatch(_ s: RowHover.Swatch, palette: DropdownPalette) -> some View {
        let shape = RoundedRectangle(cornerRadius: 1.5)
        Group {
            switch s {
            case .solid(let i): shape.fill(palette.fill(.series(i)))
            case .hollow(let i): shape.strokeBorder(palette.fill(.series(i)), lineWidth: 1.5)
            case .unknown: shape.strokeBorder(palette.textMuted, lineWidth: 1.5)
            case .none: Color.clear
            }
        }
        .frame(width: 8, height: 8)
    }
}
