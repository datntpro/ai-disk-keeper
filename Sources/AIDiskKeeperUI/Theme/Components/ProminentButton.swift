import SwiftUI

extension View {
    /// Primary action button: `adkAccent` fill with the label in `adkOnAccent` (4.5:1 in both appearances).
    /// A custom style is required: AppKit draws `.borderedProminent` itself and ignores `foregroundStyle`,
    /// which left a white label on the light-teal dark accent (~1.9:1).
    ///
    /// `defaultAction` (Return) is opt-in: two prominent buttons on one screen must not both claim Return, and
    /// Return must never trigger a cleanup/trash flow. Only pass `true` for a single safe button per screen.
    func adkProminentButton(defaultAction: Bool = false) -> some View {
        buttonStyle(ADKProminentButtonStyle()).keyboardShortcut(defaultAction ? .defaultAction : nil)
    }
}

struct ADKProminentButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var controlSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isFocused) private var isFocused

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: ADKTheme.Radius.sm, style: .continuous)
        configuration.label
            .font(controlSize == .large ? .title3.weight(.semibold) : .body.weight(.medium))
            .foregroundStyle(Color.adkOnAccent)
            .padding(.horizontal, controlSize == .small ? 8 : controlSize == .large ? 18 : 12)
            .padding(.vertical, controlSize == .small ? 3 : controlSize == .large ? 9 : 5)
            .background(shape.fill(configuration.isPressed ? Color.adkAccentHover : Color.adkAccent))
            .contentShape(shape)
            // Custom styles draw their own chrome, so the system focus ring is not shown: draw one for the Button's own
            // keyboard focus (no extra `.focusable`, which would add a second Tab stop).
            .overlay { if isFocused && isEnabled { shape.inset(by: -2).stroke(Color.accentColor, lineWidth: 2) } }
            .opacity(isEnabled ? 1 : 0.4)
            // Apple-style touch feedback: push to 0.97 on press (ease-out ~100 ms), spring back on release.
            .scaleEffect(reduceMotion ? 1 : (configuration.isPressed ? AppleMotion.pressScale : 1))
            .animation(reduceMotion ? nil : (configuration.isPressed ? AppleMotion.pressIn : AppleMotion.pressOut),
                       value: configuration.isPressed)
    }
}
