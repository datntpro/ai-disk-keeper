import SwiftUI

/// The presentational chrome of the cleanup review sheet: title, dry-run banner, three summary stats, the list and the
/// footer. It holds no plan, countdown, focus or keyboard-shortcut logic: those stay in `CleanupReviewSheet`, which
/// passes its own rows and buttons in. (Adopted by the sheet in Phase 2.)
struct ReviewSheetShell<Rows: View, Footer: View>: View {
    struct Stat: Equatable, Identifiable {
        let title: String
        let value: String
        var muted = false
        var id: String { title }
    }

    let title: String
    var dryRunBanner = true
    let summary: [Stat]
    /// False for static renders: `ImageRenderer` draws nothing inside a `ScrollView`.
    var scrolls = true
    @ViewBuilder var list: Rows
    @ViewBuilder var footer: Footer

    var body: some View {
        VStack(alignment: .leading, spacing: ADKTheme.Spacing.md) {
            VStack(alignment: .leading, spacing: ADKTheme.Spacing.xs) {
                Text(title).font(.title2.bold()).foregroundStyle(.adkText)
                if dryRunBanner { Text(CleanupCopy.dryRun).foregroundStyle(.adkText2) }
            }
            HStack(spacing: ADKTheme.Spacing.md) { ForEach(summary) { stat($0) } }
            if scrolls { ScrollView { listBody } } else { listBody; Spacer(minLength: 0) }
            Divider()
            footer
        }
        .padding(ADKTheme.Spacing.xl)
    }

    private var listBody: some View { list.frame(maxWidth: .infinity, alignment: .leading) }

    private func stat(_ s: Stat) -> some View {
        SectionCard(padding: ADKTheme.Spacing.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text(s.title).font(.caption).foregroundStyle(.adkText3)
                Text(s.value).font(.title3.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(s.muted ? .adkText3 : .adkText)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(CleanupCopy.itemAndReason(name: s.title, reason: s.value))
    }
}
