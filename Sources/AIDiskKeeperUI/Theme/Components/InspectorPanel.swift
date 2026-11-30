import SwiftUI

/// The right-hand inspector shell: title, path, size, then a note, key/value details and a stack of actions.
/// Each slot is supplied by the caller; pass `{}` for one you don't need. It does not scroll: wrap it in a
/// `ScrollView` where the content can be long.
struct InspectorPanel<Note: View, Details: View, Actions: View>: View {
    let title: String
    var path: String?
    var size: Int64?
    @ViewBuilder var note: Note
    @ViewBuilder var details: Details
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(alignment: .leading, spacing: ADKTheme.Spacing.md) {
            VStack(alignment: .leading, spacing: ADKTheme.Spacing.xs) {
                Text(title).font(ADKTheme.Font.title).foregroundStyle(.adkText)
                if let path { PathText(path) }
                if let size { SizeText(size).font(ADKTheme.Font.headline).foregroundStyle(.adkText) }
            }
            .accessibilityElement(children: .contain)
            note
            VStack(alignment: .leading, spacing: ADKTheme.Spacing.sm) { details }
            VStack(alignment: .leading, spacing: ADKTheme.Spacing.sm) { actions }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .padding(ADKTheme.Spacing.lg)
    }
}

/// One label / value line for the `details` slot.
struct InspectorKeyValueRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(ADKTheme.Font.callout).foregroundStyle(.adkText2)
            Spacer(minLength: ADKTheme.Spacing.sm)
            Text(value).font(ADKTheme.Font.callout).foregroundStyle(.adkText).monospacedDigit()
                .multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }
}
