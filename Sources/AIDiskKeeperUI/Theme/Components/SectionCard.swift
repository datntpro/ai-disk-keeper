import SwiftUI

/// A raised surface with a hairline border (a stronger one under Increase Contrast).
/// `elevation` defaults to `.flat`, which draws exactly the hairline card; `.raised` adds the contact shadow.
struct SectionCard<Content: View>: View {
    var padding: CGFloat = ADKTheme.Spacing.lg
    var elevation: ADKElevation = .flat
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .background(.adkSurface, in: RoundedRectangle(cornerRadius: ADKTheme.Radius.lg))
            .adkElevation(elevation, cornerRadius: ADKTheme.Radius.lg)
    }
}
