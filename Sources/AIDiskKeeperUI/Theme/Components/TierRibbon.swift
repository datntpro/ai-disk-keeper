import DiskKeeperCore
import SwiftUI

/// The Safe / Review / Keep summary: three tiles, each glyph + label + bytes and an optional action.
/// Stacks vertically at accessibility text sizes. Keep never gets an action: it is not cleanable.
struct TierRibbon: View {
    let tierBytes: [RiskTier: Int64]
    var showKeep = true
    /// Action button title per tier. A tier without a title has no button.
    var actionTitles: [RiskTier: String] = [:]
    var action: (RiskTier) -> Void = { _ in }

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.adkIncreasedContrast) private var increasedContrast

    static func stacksVertically(_ size: DynamicTypeSize) -> Bool { size.isAccessibilitySize }

    static func visibleTiers(showKeep: Bool) -> [RiskTier] { showKeep ? [.safe, .review, .keep] : [.safe, .review] }

    /// The title of the button a tier shows, or nil. Keep never has one.
    static func actionTitle(for tier: RiskTier, in titles: [RiskTier: String]) -> String? {
        tier == .keep ? nil : titles[tier]
    }

    var body: some View {
        let tiers = Self.visibleTiers(showKeep: showKeep)
        if Self.stacksVertically(typeSize) {
            VStack(spacing: ADKTheme.Spacing.sm) { ForEach(tiers, id: \.self) { tile($0) } }
        } else {
            HStack(alignment: .top, spacing: ADKTheme.Spacing.md) { ForEach(tiers, id: \.self) { tile($0) } }
        }
    }

    private func tile(_ tier: RiskTier) -> some View {
        let s = TierStyle.style(for: tier)
        let title = Self.actionTitle(for: tier, in: actionTitles)
        return VStack(alignment: .leading, spacing: ADKTheme.Spacing.xs) {
            HStack(spacing: 5) {
                TierGlyph(kind: s.glyph, color: s.ink)
                Text(s.label).font(.caption.weight(.semibold))
            }
            .foregroundStyle(s.ink)
            SizeText(max(tierBytes[tier] ?? 0, 0)).font(.title3.weight(.semibold)).foregroundStyle(.adkText)
            if tier == .keep {
                Text(loc("tierRibbon.keepNote", "not cleanable")).font(.caption).foregroundStyle(.adkText2)
            }
            if let title {
                Button(title) { action(tier) }
                    .buttonStyle(.plain).font(.caption.weight(.semibold)).foregroundStyle(.adkAccent)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(ADKTheme.Spacing.md)
        .background(s.softFill, in: RoundedRectangle(cornerRadius: ADKTheme.Radius.md))
        .overlay {
            if increasedContrast {
                RoundedRectangle(cornerRadius: ADKTheme.Radius.md).strokeBorder(.adkLineStrong, lineWidth: ADKTheme.hairline)
            }
        }
        .accessibilityElement(children: .contain)
    }
}
