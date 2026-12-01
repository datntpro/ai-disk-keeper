import SwiftUI

/// Apple-design motion language (WWDC "Designing Fluid Interfaces") layered on top of the existing visuals.
///
/// Two rules hold everywhere:
/// - Controls respond on touch-down, not on release, and springs are interruptible (they start from the current value).
/// - Every effect is gated by Reduce Motion. Under it, state changes jump straight to the end with no animation.
///
/// This enum only holds the numbers and curves; the shared `ButtonStyle` and `ViewModifier`s below apply them.
enum AppleMotion {
    // MARK: Touch feedback (every tappable control)
    /// Pressed label scale.
    static let pressScale: CGFloat = 0.97
    /// Into the pressed state: quick ease-out (~100 ms) so it answers the finger immediately.
    static let pressIn = Animation.easeOut(duration: 0.1)
    /// Back out: interruptible spring that bounces back from wherever the press left it.
    static let pressOut = Animation.spring(response: 0.3, dampingFraction: 0.6)

    // MARK: Result list rows — each row 75 ms after the previous, slide up + fade in.
    static let rowStagger: TimeInterval = 0.075
    static let rowSlide: CGFloat = 8
    /// Upper bound on the entrance delay of any row, so long lists never leave rows hidden for seconds (#230).
    static let rowStaggerMax: TimeInterval = 0.3
    /// Delay before row `index` starts its entrance: `index * 75 ms`, capped at `rowStaggerMax`.
    static func rowDelay(index: Int) -> TimeInterval { min(Double(max(index, 0)) * rowStagger, rowStaggerMax) }
    /// Time after which every row's entrance has finished (longest delay + spring settle margin).
    static let rowEntranceTotal: TimeInterval = rowStaggerMax + 0.5
    static let rowAppear = Animation.spring(response: 0.4, dampingFraction: 0.86)

    // MARK: Selection tick — 60% → 100%, decelerating (~0.35 s spring).
    static let tickFromScale: CGFloat = 0.6
    static let tickPop = Animation.spring(response: 0.35, dampingFraction: 0.8)

    // MARK: Confirm sheet content — settles in with an iOS-like spring (~500 ms), interruptible.
    static let sheetPresent = Animation.spring(response: 0.5, dampingFraction: 0.825)

    // MARK: Done state — ring sweeps (0.3 s) then settles to a tick (0.17 s); total ~0.47 s.
    static let doneRing = Animation.easeOut(duration: 0.3)
    static let doneTick = Animation.spring(response: 0.17, dampingFraction: 0.7)

    // MARK: Toggles / switches.
    static let toggle = Animation.easeInOut(duration: 0.15)

    /// `nil` under Reduce Motion, so callers skip straight to the final state.
    static func animation(_ base: Animation, reduceMotion: Bool) -> Animation? { reduceMotion ? nil : base }
}

/// Shared touch feedback for plain/text buttons: press pushes the label to 0.97 (ease-out ~100 ms),
/// release springs back (interruptible). Keeps the default plain look; only adds the scale. Honors Reduce Motion.
///
/// Chrome'd primary buttons get the same feel from `ADKProminentButtonStyle`, which draws its own background.
struct ADKPressableButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(reduceMotion ? 1 : (configuration.isPressed ? AppleMotion.pressScale : 1))
            .animation(reduceMotion ? nil : (configuration.isPressed ? AppleMotion.pressIn : AppleMotion.pressOut),
                       value: configuration.isPressed)
    }
}

extension View {
    /// Apple-style press feedback on a plain button (scale 0.97 in, spring back out).
    func adkPressable() -> some View { buttonStyle(ADKPressableButtonStyle()) }
}

/// Row entrance: slide up + fade in, delayed by `index * 75 ms`.
///
/// `active` is false in static renders (snapshots) and the modifier also no-ops under Reduce Motion; in both cases
/// the row is shown in its final position immediately, so the rendered result is unchanged.
struct AppleStaggeredAppear: ViewModifier {
    let index: Int
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    func body(content: Content) -> some View {
        let animate = active && !reduceMotion
        let visible = shown || !animate
        content
            .opacity(visible ? 1 : 0)
            .offset(y: visible ? 0 : AppleMotion.rowSlide)
            .onAppear {
                guard animate, !shown else { return }
                withAnimation(AppleMotion.rowAppear.delay(AppleMotion.rowDelay(index: index))) { shown = true }
            }
    }
}

/// Content entrance for a presented sheet: a small scale + fade that settles with the iOS-like spring.
/// `active` is false in static renders and the effect no-ops under Reduce Motion, leaving the final layout unchanged.
struct AppleSheetEntrance: ViewModifier {
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    func body(content: Content) -> some View {
        let animate = active && !reduceMotion
        let settled = shown || !animate
        content
            .scaleEffect(settled ? 1 : 0.98)
            .opacity(settled ? 1 : 0)
            .onAppear {
                guard animate, !shown else { return }
                withAnimation(AppleMotion.sheetPresent) { shown = true }
            }
    }
}

extension View {
    /// Staggered row entrance (slide up + fade), delayed by `index`. No-op in static renders / Reduce Motion.
    func appleStaggeredAppear(index: Int, active: Bool) -> some View {
        modifier(AppleStaggeredAppear(index: index, active: active))
    }

    /// Spring entrance for sheet content. No-op in static renders / Reduce Motion.
    func appleSheetEntrance(active: Bool) -> some View {
        modifier(AppleSheetEntrance(active: active))
    }
}

/// Success glyph for the done state: a ring sweeps in (0.3 s) then a checkmark springs (0.17 s).
/// In static renders / Reduce Motion it shows the final tick with the ring already full.
struct AppleSuccessMark: View {
    /// False in static renders (snapshots), where `onAppear` animations never run.
    var active = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var ring: CGFloat = 0
    @State private var tick: CGFloat = 0

    var body: some View {
        let animate = active && !reduceMotion
        ZStack {
            Circle()
                .trim(from: 0, to: animate ? ring : 1)
                .stroke(.adkSafe, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Image(systemName: "checkmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.adkSafe)
                .scaleEffect(animate ? tick : 1)
        }
        .frame(width: 22, height: 22)
        .onAppear {
            guard animate else { return }
            withAnimation(AppleMotion.doneRing) { ring = 1 }
            withAnimation(AppleMotion.doneTick.delay(0.3)) { tick = 1 }
        }
        .accessibilityHidden(true)
    }
}
