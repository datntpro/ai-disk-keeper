import SwiftUI

/// How far a surface sits above the page. `flat` is a hairline only; `raised` adds a soft contact shadow;
/// `overlay` is for sheets and popovers. Values: docs/design-tokens.md.
enum ADKElevation: CaseIterable, Sendable {
    case flat, raised, overlay

    struct Shadow: Equatable {
        let alpha: Double      // opacity of a black shadow
        let radius: CGFloat
        let y: CGFloat
    }

    /// The shadow for a level, or nil when it has none. The `overlay` light shadow is a warm black (20,16,10) in
    /// the spec; a neutral black at the same alpha is within a rounding step of it.
    func shadow(dark: Bool) -> Shadow? {
        switch (self, dark) {
        case (.flat, _): nil
        case (.raised, false): Shadow(alpha: 0.06, radius: 1, y: 1)
        case (.raised, true): Shadow(alpha: 0.4, radius: 1, y: 1)
        case (.overlay, false): Shadow(alpha: 0.22, radius: 20, y: 10)
        case (.overlay, true): Shadow(alpha: 0.5, radius: 22, y: 12)
        }
    }

    /// Whether the level draws a hairline in the normal case. `overlay` relies on its shadow alone.
    var hasHairline: Bool { self != .overlay }
}

private struct ADKElevationModifier: ViewModifier {
    let level: ADKElevation
    let cornerRadius: CGFloat
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.adkIncreasedContrast) private var increasedContrast

    func body(content: Content) -> some View {
        let shadow = reduceTransparency ? nil : level.shadow(dark: colorScheme == .dark)
        // Without its shadow (Reduce Transparency) a raised surface still needs an edge, so it gets the strong line.
        let strong = increasedContrast || (reduceTransparency && level != .flat)
        let border = level.hasHairline || strong
        content
            .shadow(color: shadow.map { Color(white: 0, opacity: $0.alpha) } ?? .clear,
                    radius: shadow?.radius ?? 0, y: shadow?.y ?? 0)
            .overlay {
                if border {
                    RoundedRectangle(cornerRadius: cornerRadius)
                        .strokeBorder(strong ? .adkLineStrong : .adkLine, lineWidth: ADKTheme.hairline)
                }
            }
    }
}

extension View {
    /// Applies an elevation level: shadow plus hairline, dropping the shadow for a `lineStrong` border under Reduce
    /// Transparency. `cornerRadius` must match the surface's own shape.
    func adkElevation(_ level: ADKElevation, cornerRadius: CGFloat = ADKTheme.Radius.lg) -> some View {
        modifier(ADKElevationModifier(level: level, cornerRadius: cornerRadius))
    }
}
