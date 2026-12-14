import SwiftUI

/// A module marks the header that holds its trailing controls (Refresh, Export…). The narrow window's overlay
/// inspector floats over the module content, so it starts below the lowest marked header.
enum InspectorClearance {
    static let space = "adk.moduleContent"
}

struct InspectorClearanceKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

extension View {
    /// Reports this view's bottom edge, in module-content coordinates, as space the overlay inspector must not cover.
    func reservesInspectorClearance() -> some View {
        background(GeometryReader { proxy in
            Color.clear.preference(key: InspectorClearanceKey.self, value: proxy.frame(in: .named(InspectorClearance.space)).maxY)
        })
    }
}
