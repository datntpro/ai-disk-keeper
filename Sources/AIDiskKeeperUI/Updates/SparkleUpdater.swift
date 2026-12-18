import AppKit
import Foundation
import Sparkle

/// Sparkle 2 behind `UpdaterControlling`. Policy, all enforced here and in Packaging/Info.plist:
/// - The permission prompt appears on the second launch (no `SUEnableAutomaticChecks`), then checks run daily.
/// - Never installs on its own: `SUAllowsAutomaticUpdates` and `SUAutomaticallyUpdate` are false, and
///   `automaticallyDownloadsUpdates` is forced off at start.
/// - Sends nothing but the appcast GET: no system profile (`SUEnableSystemProfiling` false, no feed parameters), no ID.
/// - Updates must carry a valid EdDSA signature for `SUPublicEDKey`; the feed must be HTTPS (checked before start).
@MainActor
final class SparkleUpdater: NSObject, UpdaterControlling, SPUUpdaterDelegate {
    private var controller: SPUStandardUpdaterController?

    override init() {
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
    }

    /// False when Sparkle refused to start (a bad configuration): the caller then treats updates as unavailable.
    func start() -> Bool {
        guard let controller else { return false }
        controller.updater.automaticallyDownloadsUpdates = false
        controller.updater.sendsSystemProfile = false
        do { try controller.updater.start() } catch { return false }
        return true
    }

    var automaticallyChecksForUpdates: Bool {
        get { controller?.updater.automaticallyChecksForUpdates ?? false }
        set { controller?.updater.automaticallyChecksForUpdates = newValue }
    }

    var canCheckForUpdates: Bool { controller?.updater.canCheckForUpdates ?? false }

    func checkForUpdates() { controller?.checkForUpdates(nil) }

    // MARK: SPUUpdaterDelegate

    /// No query parameters, ever (the default would add the system profile when profiling is on).
    nonisolated func feedParameters(for updater: SPUUpdater, sendingSystemProfile: Bool) -> [[String: String]] { [] }
}
