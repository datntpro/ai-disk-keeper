import DiskKeeperCore
import SwiftUI

/// The 6 pt safe / review / keep mini bar, drawn in one Canvas.
struct TierSplitBar: View {
    let split: [RiskTier: Int64]

    var body: some View {
        let parts = RiskTier.allCases.map { ($0, max(split[$0] ?? 0, 0)) }
        let total = parts.reduce(Int64(0)) { $0 + $1.1 }
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.adkSunken))
            guard total > 0 else { return }
            var x: CGFloat = 0
            for (tier, b) in parts where b > 0 {
                let w = size.width * CGFloat(b) / CGFloat(total)
                ctx.fill(Path(CGRect(x: x, y: 0, width: w, height: size.height)),
                         with: .color(TierStyle.style(for: tier).color))
                x += w
            }
        }
        .frame(height: 6)
        .clipShape(Capsule())
        .accessibilityHidden(true)
    }
}
