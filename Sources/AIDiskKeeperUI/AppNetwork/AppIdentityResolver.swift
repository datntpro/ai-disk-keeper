import AppKit
import Darwin

/// What a row shows for a process. `id` groups processes of the same app; a `nil` icon draws the generic one.
struct AppIdentity {
    let id: String
    let name: String
    var icon: NSImage?
}

@MainActor
protocol AppIdentityResolving: AnyObject {
    func identity(pid: Int32, name: String) -> AppIdentity
    /// Forgets everything that was looked up.
    func reset()
}

/// Which group a process belongs to, decided from its executable path alone.
enum AppNetworkProcessOrigin: Equatable {
    /// Inside a bundle: the outermost `.app`.
    case app(String)
    /// WebKit's and Safari's XPC services. They live outside any `.app`, and WebKit's are shared by every app with a
    /// web view, so they are one row.
    case webKit
    /// Any other executable, shown by its full file name (nettop cuts names to 15 characters).
    case executable(path: String, name: String)
    /// No readable path: the nettop name is all there is.
    case unknown(name: String)

    static let webKitID = "webkit"

    init(path: String?, name: String) {
        guard let path else {
            self = .unknown(name: name)
            return
        }
        let file = (path as NSString).lastPathComponent
        if let app = Self.outermostApp(of: path) {
            self = .app(app)
        } else if (file.hasPrefix("com.apple.WebKit.") && path.contains("/WebKit.framework/")) || file.hasPrefix("com.apple.Safari.") {
            self = .webKit
        } else {
            self = .executable(path: path, name: file)
        }
    }

    /// The first `.app` component from the root: `/A.app/Contents/…/B Helper.app/…` gives `/A.app`.
    static func outermostApp(of path: String) -> String? {
        let parts = path.split(separator: "/")
        guard let i = parts.dropLast().firstIndex(where: { $0.hasSuffix(".app") }) else { return nil }
        return "/" + parts[...i].joined(separator: "/")
    }
}

/// Reads the executable path (never the arguments), so helpers group under their app. Cached per process until `reset`.
@MainActor
final class LiveAppIdentityResolver: AppIdentityResolving {
    private struct Key: Hashable {
        let pid: Int32
        let name: String
    }
    private var cache: [Key: AppIdentity] = [:]

    func identity(pid: Int32, name: String) -> AppIdentity {
        let key = Key(pid: pid, name: name)
        if let hit = cache[key] { return hit }
        let found = lookUp(pid: pid, name: name)
        cache[key] = found
        return found
    }

    func reset() { cache = [:] }

    private func lookUp(pid: Int32, name: String) -> AppIdentity {
        Self.identity(of: AppNetworkProcessOrigin(path: Self.executablePath(pid), name: name))
    }

    static func identity(of origin: AppNetworkProcessOrigin) -> AppIdentity {
        switch origin {
        case .app(let app):
            var title = FileManager.default.displayName(atPath: app)
            if title.hasSuffix(".app") { title.removeLast(4) }
            return AppIdentity(id: app, name: title, icon: NSWorkspace.shared.icon(forFile: app))
        case .webKit:
            let safari = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Safari")
            return AppIdentity(id: AppNetworkProcessOrigin.webKitID, name: AppNetworkCopy.webKit,
                               icon: safari.map { NSWorkspace.shared.icon(forFile: $0.path) })
        case .executable(let path, let name):
            return AppIdentity(id: path, name: name)
        case .unknown(let name):
            return AppIdentity(id: "name:\(name)", name: name)
        }
    }

    private static func executablePath(_ pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
    }
}
