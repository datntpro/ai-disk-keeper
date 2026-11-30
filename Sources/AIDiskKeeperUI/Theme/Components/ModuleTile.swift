import DiskKeeperCore
import SwiftUI

/// A module entry point: icon, title, size, a tier-split mini bar and an optional badge.
struct ModuleTile: View {
    let symbol: String
    let title: String
    let bytes: Int64
    var tierSplit: [RiskTier: Int64] = [:]
    var badge: String?
    /// One line under the size, e.g. what the module holds. Optional.
    var caption: String?
    let action: () -> Void

    private var splitDescription: String {
        RiskTier.allCases.compactMap { tier in
            guard let b = tierSplit[tier], b > 0 else { return nil }
            return "\(Formatting.bytes(b)) \(TierStyle.style(for: tier).label)"
        }.joined(separator: ", ")
    }

    private var a11yLabel: String {
        let detail = [Formatting.bytes(bytes), splitDescription, caption ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")
        return loc("tile.a11y", "\(title), \(detail)")
    }

    var body: some View {
        Button(action: action) {
            SectionCard {
                VStack(alignment: .leading, spacing: ADKTheme.Spacing.sm) {
                    HStack {
                        Image(systemName: symbol).symbolRenderingMode(.hierarchical)
                            .font(.title2).foregroundStyle(.adkAccent)
                        Spacer()
                        if let badge {
                            Text(badge).font(.caption.weight(.semibold)).foregroundStyle(.adkAccent)
                                .padding(.horizontal, 8).padding(.vertical, 2)
                                .background(.adkAccentSoft, in: Capsule())
                        }
                    }
                    Text(title).font(ADKTheme.Font.headline).foregroundStyle(.adkText)
                    SizeText(bytes).font(.title3).foregroundStyle(.adkText)
                    TierSplitBar(split: tierSplit)
                    if let caption {
                        Text(caption).font(ADKTheme.Font.caption).foregroundStyle(.adkText2).lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(a11yLabel)
        .accessibilityAddTraits(.isButton)
    }
}
