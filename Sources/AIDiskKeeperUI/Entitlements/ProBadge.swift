import SwiftUI

/// "PRO" capsule (+ "Pro — free during beta" in `.full`). Display only: never changes whether anything is enabled.
public struct ProBadge: View {
    public enum Style { case compact, full }
    let feature: ProFeature
    let style: Style

    public init(_ feature: ProFeature, style: Style = .compact) {
        self.feature = feature
        self.style = style
    }

    public var body: some View {
        if Entitlements.access(feature) != .included {
            HStack(spacing: 4) {
                Text(verbatim: "PRO")   // product tier name, not translated
                    .font(.caption2.weight(.semibold)).padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                    .foregroundStyle(Color.accentColor)
                if style == .full { Text(ProCopy.full).font(.caption).foregroundStyle(.secondary) }
            }
            .fixedSize()
            .help(ProCopy.help)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(ProCopy.full)
        }
    }
}
