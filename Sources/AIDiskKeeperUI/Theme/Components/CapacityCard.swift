import DiskKeeperCore
import SwiftUI

/// A volume's capacity: name, free of total, the stacked layer bar and the Safe / Review / Keep tri-tiles.
struct CapacityCard: View {
    let volumeName: String
    let total: Int64
    let free: Int64
    let layerSegments: [StrataSegment]
    let tierBytes: [RiskTier: Int64]
    var showKeep = true

    var body: some View {
        SectionCard(elevation: .raised) {
            VStack(alignment: .leading, spacing: ADKTheme.Spacing.md) {
                HStack(alignment: .firstTextBaseline) {
                    Text(volumeName).font(ADKTheme.Font.headline).foregroundStyle(.adkText)
                    Spacer()
                    Text(loc("capacity.freeOf", "\(Formatting.bytes(free)) free of \(Formatting.bytes(total))"))
                        .font(ADKTheme.Font.callout).foregroundStyle(.adkText2).monospacedDigit()
                }
                StrataBar(segments: layerSegments, total: total, free: free)
                TierRibbon(tierBytes: tierBytes, showKeep: showKeep)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
    }
}
