import AppKit
import DiskKeeperCore
import XCTest
@testable import AIDiskKeeperUI

@MainActor
final class AppIdentityTests: XCTestCase {
    private let webKit = "/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/com.apple.WebKit.Networking.xpc/Contents/MacOS/com.apple.WebKit.Networking"
    private let cryptexWebKit = "/System/Volumes/Preboot/Cryptexes/OS/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/com.apple.WebKit.Networking.xpc/Contents/MacOS/com.apple.WebKit.Networking"
    private let safeBrowsing = "/System/Library/PrivateFrameworks/SafariSafeBrowsing.framework/Versions/A/XPCServices/com.apple.Safari.SafeBrowsing.Service.xpc/Contents/MacOS/com.apple.Safari.SafeBrowsing.Service"

    private func origin(_ path: String?, _ name: String = "com.apple.WebKi") -> AppNetworkProcessOrigin {
        AppNetworkProcessOrigin(path: path, name: name)
    }

    func testWebKitAndSafariServicesAreOneGroup() {
        for path in [webKit, cryptexWebKit, safeBrowsing] { XCTAssertEqual(origin(path), .webKit, path) }
        let identity = LiveAppIdentityResolver.identity(of: .webKit)
        XCTAssertEqual(identity.id, "webkit")
        XCTAssertEqual(identity.name, AppNetworkCopy.webKit)
    }

    func testWebKitServicesAreSummedIntoOneRow() {
        let rates = [(webKit, Int32(1)), (cryptexWebKit, 2), (safeBrowsing, 3)].map { _, pid in
            AppNetworkProcessRate(pid: pid, name: "com.apple.WebKi", down: 2000, up: 100)
        }
        let paths = [Int32(1): webKit, 2: cryptexWebKit, 3: safeBrowsing]
        let top = AppNetworkRanking.top(rates) { rate in
            let identity = LiveAppIdentityResolver.identity(of: origin(paths[rate.pid]))
            return AppNetworkOwner(id: identity.id, name: identity.name)
        }
        XCTAssertEqual(top, [AppNetworkUsage(id: "webkit", name: AppNetworkCopy.webKit, pid: 1, down: 6000, up: 300)])
    }

    func testOtherExecutablesUseTheFullFileName() {
        XCTAssertEqual(origin("/usr/libexec/nesessionmanager", "nesessionmanage"),
                       .executable(path: "/usr/libexec/nesessionmanager", name: "nesessionmanager"))
        XCTAssertEqual(origin("/opt/tools/com.apple.WebKit.fake", "x"),
                       .executable(path: "/opt/tools/com.apple.WebKit.fake", name: "com.apple.WebKit.fake"))
        XCTAssertEqual(origin(nil, "nesessionmanage"), .unknown(name: "nesessionmanage"))
    }

    func testHelpersGroupUnderTheOutermostApp() {
        XCTAssertEqual(origin("/Applications/Google Chrome.app/Contents/Frameworks/H.framework/Helpers/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper"),
                       .app("/Applications/Google Chrome.app"))
        XCTAssertNil(AppNetworkProcessOrigin.outermostApp(of: "/usr/bin/curl"))
        XCTAssertNil(AppNetworkProcessOrigin.outermostApp(of: "/tmp/tool.app"), "the executable itself is not a bundle")
    }
}

/// Measured, never guessed: the rate columns hold the widest rate, and the WebKit label fits beside them at 320 pt.
@MainActor
final class AppNetworkRowWidthTests: XCTestCase {
    private func width(_ text: String, _ font: NSFont) -> CGFloat { (text as NSString).size(withAttributes: [.font: font]).width }

    func testRatesAndTheWebKitLabelFit() {
        let rate = NSFont.monospacedDigitSystemFont(ofSize: NSFont.preferredFont(forTextStyle: .caption1).pointSize, weight: .regular)
        for unit in ["B/s", "KB/s", "MB/s", "GB/s", "Kb/s", "Mb/s", "Gb/s"] {
            for arrow in ["↓", "↑"] {
                XCTAssertLessThanOrEqual(width("\(arrow) 999 \(unit)", rate), AppNetworkRowView.rateWidth, unit)
            }
        }
        // 320 pt popover, 14 pt padding, 8 pt row inset; icon, name and two rates with three gaps.
        let nameRoom = 320 - 2 * 14 - 2 * 8 - AppNetworkRowView.iconSize - 3 * AppNetworkRowView.spacing - 2 * AppNetworkRowView.rateWidth
        let name = NSFont.systemFont(ofSize: NSFont.preferredFont(forTextStyle: .callout).pointSize)
        for label in ["Safari & web views", "Safari & web view"] { XCTAssertLessThanOrEqual(width(label, name), nameRoom, label) }
    }
}
