import Foundation
import Observation

/// The small slice of Sparkle the app uses, so the consent logic is testable without loading Sparkle.
@MainActor
protocol UpdaterControlling: AnyObject {
    /// Sparkle stores the answer in the user defaults; false until the user has answered the permission prompt.
    var automaticallyChecksForUpdates: Bool { get set }
    var canCheckForUpdates: Bool { get }
    func checkForUpdates()
}

/// The state behind the "Check for Updates…" menu item and the Settings toggle.
///
/// Privacy contract (PRIVACY.md): the only network request is Sparkle's GET of the appcast. No install ID, no system
/// profile, nothing else is sent. Nothing is ever installed without the user pressing Install in Sparkle's window.
@MainActor @Observable
public final class UpdateSettingsModel {
    /// Mirrors the updater's setting; views read this so they refresh.
    public private(set) var automaticChecks: Bool
    @ObservationIgnored private let controller: UpdaterControlling?
    @ObservationIgnored private let openFallback: @MainActor () -> Void

    /// `controller` is nil when updates cannot run (an unpackaged `swift run` build, or a bad Info.plist):
    /// "Check for Updates…" then opens the releases page and the toggle is disabled.
    init(controller: UpdaterControlling?, openFallback: @escaping @MainActor () -> Void) {
        self.controller = controller
        self.openFallback = openFallback
        self.automaticChecks = controller?.automaticallyChecksForUpdates ?? false
    }

    public var isAvailable: Bool { controller != nil }

    public var canCheckNow: Bool { controller?.canCheckForUpdates ?? true }

    /// The user flipped the toggle in Settings. This is explicit consent (or withdrawal), and it also stops
    /// Sparkle's own permission prompt from appearing later.
    public func setAutomaticChecks(_ on: Bool) {
        guard let controller else { return }
        controller.automaticallyChecksForUpdates = on
        automaticChecks = controller.automaticallyChecksForUpdates
    }

    /// Re-reads the updater's value (it changes when the user answers Sparkle's permission prompt).
    public func refresh() {
        automaticChecks = controller?.automaticallyChecksForUpdates ?? false
    }

    /// A manual check always works, whatever the automatic setting says, and is always the user's own action.
    public func checkNow() {
        if let controller { controller.checkForUpdates() } else { openFallback() }
    }
}
