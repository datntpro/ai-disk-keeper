import DiskKeeperCore
import SwiftUI

/// The battery's own report. Read-only and free. Hidden entirely on a Mac without a battery.
struct StorageBatteryCard: View {
    let model: BatteryHealthModel

    var body: some View {
        Group {
            if model.state != .unavailable { card }
        }
        .task { model.refreshIfNeeded() }
    }

    private var card: some View {
        SectionCard {
            VStack(alignment: .leading, spacing: ADKTheme.Spacing.sm) {
                Text(BatteryCopy.title).font(.headline)
                switch model.state {
                case .idle, .loading, .unavailable:
                    Text(BatteryCopy.loading).foregroundStyle(.adkText2)
                case .ready(let h):
                    ready(h)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private func ready(_ h: BatteryHealth) -> some View {
        if h.needsAttention {
            Label(BatteryCopy.warning, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.adkReviewInk)
        }
        Grid(alignment: .leading, horizontalSpacing: ADKTheme.Spacing.lg, verticalSpacing: ADKTheme.Spacing.xs) {
            if let c = h.chargePercent { row(BatteryCopy.charge, BatteryCopy.percent(c)) }
            if let m = h.maximumCapacityPercent { row(BatteryCopy.capacity, BatteryCopy.percent(m)) }
            row(BatteryCopy.cycles, BatteryCopy.cyclesOf(h.cycleCount, BatteryHealth.defaultDesignCycles))
            if let t = h.temperatureCelsius { row(BatteryCopy.temperature, BatteryCopy.celsius(t)) }
            row(BatteryCopy.power, BatteryCopy.powerState(h))
        }
        .monospacedDigit()
        Text(BatteryCopy.note).font(.caption).foregroundStyle(.adkText3)
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.adkText2)
            Text(value)
        }
    }
}
