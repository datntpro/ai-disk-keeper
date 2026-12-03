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

/// Reads the executable path (never the arguments) and walks up to the outermost `.app`, so helpers group under their
/// app. Cached per process until `reset`.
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

    /// The first `.app` component from the root: `/A.app/Contents/…/B Helper.app/…` gives `/A.app`.
    nonisolated static func outermostApp(of path: String) -> String? {
        let parts = path.split(separator: "/")
        guard let i = parts.dropLast().firstIndex(where: { $0.hasSuffix(".app") }) else { return nil }
        return "/" + parts[...i].joined(separator: "/")
    }

    private func lookUp(pid: Int32, name: String) -> AppIdentity {
        let path = Self.executablePath(pid)
        if let app = path.flatMap(Self.outermostApp) {
            var title = FileManager.default.displayName(atPath: app)
            if title.hasSuffix(".app") { title.removeLast(4) }
            return AppIdentity(id: app, name: title, icon: NSWorkspace.shared.icon(forFile: app))
        }
        if let running = NSRunningApplication(processIdentifier: pid), let title = running.localizedName {
            return AppIdentity(id: path ?? "pid:\(pid)", name: title, icon: running.icon)
        }
        return AppIdentity(id: path ?? "name:\(name)", name: name)
    }

    private static func executablePath(_ pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
    }
}
