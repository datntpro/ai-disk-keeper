import Foundation

enum AppNetworkCopy {
    static var title: String { loc("sysmon.net.apps.title", "Apps using the network") }
    static var webKit: String { loc("sysmon.net.apps.webkit", "Safari & web views") }
    static var toggle: String { loc("settings.sysmon.netApps", "Show apps using the network") }
    static func rowA11y(name: String, down: String, up: String) -> String {
        loc("sysmon.net.apps.a11y", "\(name): download \(down), upload \(up)")
    }
}
