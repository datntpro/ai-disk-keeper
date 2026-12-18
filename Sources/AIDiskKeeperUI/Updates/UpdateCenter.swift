import AppKit
import Foundation

/// The one update model for the whole app. `start()` is called once at launch.
@MainActor
public enum UpdateCenter {
    public private(set) static var shared = UpdateSettingsModel(controller: nil, openFallback: { openReleases() })

    private static var started = false

    /// Starts Sparkle when this is the packaged app and its Info.plist passes `UpdateConfiguration`. Otherwise
    /// (swift run, tests, a broken plist) nothing runs and the menu item opens the releases page.
    public static func start(bundle: Bundle = .main) {
        guard !started else { return }
        started = true
        guard bundle.bundleURL.pathExtension == "app",
              case .success = UpdateConfiguration.parse(bundle.infoDictionary) else { return }
        let updater = SparkleUpdater()
        guard updater.start() else { return }   // a failed start must not look like a working updater
        shared = UpdateSettingsModel(controller: updater, openFallback: { openReleases() })
    }

    private static func openReleases() {
        NSWorkspace.shared.open(AppLinks.releases)
    }
}
