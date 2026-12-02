import SwiftUI

/// Bottom bar for a selection: size, count, a hint and the one primary action.
struct SelectionActionBar: View {
    let bytes: Int64
    let countLabel: String
    var hint: String?
    let primaryTitle: String
    let count: Int
    var pro: ProFeature? = nil
    let action: () -> Void

    var body: some View {
        HStack(spacing: ADKTheme.Spacing.md) {
            SizeText(bytes, qualifier: .upTo).font(.headline)
            Text(countLabel).foregroundStyle(.adkText2)
            if let hint { Text(hint).foregroundStyle(.adkText2).lineLimit(1) }
            Spacer()
            if let pro { ProBadge(pro) }
            Button(primaryTitle, action: action)
                .adkProminentButton()
                .disabled(count == 0)
        }
        .font(.callout)
        .padding(.horizontal, ADKTheme.Spacing.lg).padding(.vertical, ADKTheme.Spacing.md)
        .adkBarBackground()
        .overlay(alignment: .top) { Rectangle().fill(.adkLine).frame(height: ADKTheme.hairline) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(SizeText.string(bytes, .upTo) + ", " + countLabel)
    }
}
