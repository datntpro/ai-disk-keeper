import DiskKeeperCore
import SwiftUI

/// A list row with a per-item mini bar. Green is the Safe share of the item; Review and Keep follow it.
struct ListRowWithBar: View {
    let title: String
    var subtitle: String?
    let total: Int64
    var tierSplit: [RiskTier: Int64] = [:]
    var qualifier: SizeText.Qualifier = .exact

    private var a11yLabel: String {
        let safe = max(tierSplit[.safe] ?? 0, 0)
        var detail = SizeText.string(total, qualifier)
        if safe > 0 { detail += ", \(Formatting.bytes(safe)) \(TierStyle.style(for: .safe).label)" }
        return loc("listRow.a11y", "\(title), \(detail)")
    }

    var body: some View {
        HStack(spacing: ADKTheme.Spacing.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(ADKTheme.Font.body).foregroundStyle(.adkText).lineLimit(1)
                if let subtitle {
                    Text(subtitle).font(ADKTheme.Font.caption).foregroundStyle(.adkText2).lineLimit(1)
                }
            }
            Spacer(minLength: ADKTheme.Spacing.sm)
            TierSplitBar(split: tierSplit).frame(width: 96)
            SizeText(total, qualifier: qualifier).font(ADKTheme.Font.callout).foregroundStyle(.adkText)
                .frame(minWidth: 64, alignment: .trailing)
        }
        .padding(.vertical, ADKTheme.Spacing.sm)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(a11yLabel)
    }
}
