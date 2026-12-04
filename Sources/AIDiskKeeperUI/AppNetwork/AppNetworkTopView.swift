import DiskKeeperCore
import SwiftUI

/// Under the network card: up to five apps by network rate. Draws nothing while there is nothing to show.
struct AppNetworkTopView: View {
    let units: NetworkUnits
    @Environment(AppNetworkModel.self) private var model: AppNetworkModel?

    var body: some View {
        if let model, !model.rows.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(AppNetworkCopy.title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(model.rows) { AppNetworkRowView(row: $0, units: units) }
            }
            .padding(.horizontal, 8)
        }
    }
}

struct AppNetworkRowView: View {
    /// Fits the widest rate ("↓ 999 MB/s", caption, monospaced digits), measured in `AppNetworkRowWidthTests`.
    static let rateWidth: CGFloat = 60
    static let spacing: CGFloat = 6
    static let iconSize: CGFloat = 16

    let row: AppNetworkModel.Row
    let units: NetworkUnits

    var body: some View {
        HStack(spacing: Self.spacing) {
            icon.frame(width: Self.iconSize, height: Self.iconSize)
            // The name takes everything the fixed icon and rate columns leave.
            Text(verbatim: row.usage.name).font(.callout).lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            rate("↓ ", row.usage.down)
            rate("↑ ", row.usage.up)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AppNetworkCopy.rowA11y(name: row.usage.name, down: spoken(row.usage.down), up: spoken(row.usage.up)))
    }

    @ViewBuilder private var icon: some View {
        if let image = row.icon {
            Image(nsImage: image).resizable()
        } else {
            Image(systemName: "gearshape").foregroundStyle(.secondary)
        }
    }

    /// Fixed-width and right-aligned, so the columns line up.
    private func rate(_ arrow: String, _ value: Double) -> some View {
        Text(verbatim: arrow + MonitorFormatting.rate(value, units: units))
            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            .lineLimit(1).minimumScaleFactor(0.85)
            .frame(width: Self.rateWidth, alignment: .trailing)
    }

    private func spoken(_ value: Double) -> String {
        SystemMonitorCopy.perSecondSpoken(MonitorFormatting.spokenAmount(value, units: units))
    }
}
