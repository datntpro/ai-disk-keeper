import Darwin
import Foundation

public struct TrashInfo: Sendable, Hashable, Codable {
    public enum State: Sendable, Hashable, Codable {
        case measured
        case needsFullDiskAccess
        case unavailable(errno: Int32?)

        /// EPERM is how macOS reports a TCC-protected `~/.Trash` for an app without Full Disk Access.
        static func from(error: Error) -> State {
            if case FileSizerError.rootInaccessible(_, let code) = error {
                return code == EPERM ? .needsFullDiskAccess : .unavailable(errno: code)
            }
            if case FileSizerError.walkFailed(_, let code) = error {
                return code == EPERM ? .needsFullDiskAccess : .unavailable(errno: code)
            }
            return .unavailable(errno: nil)
        }
    }

    public let path: String
    public let state: State
    /// nil unless `state == .measured`.
    public let allocatedBytes: Int64?
    /// Top-level entries, when readable.
    public let itemCount: Int?
    /// The volume's name for a Trash on an external volume; nil for the home Trash.
    public let volumeName: String?

    public init(path: String, state: State, allocatedBytes: Int64?, itemCount: Int?, volumeName: String? = nil) {
        self.volumeName = volumeName
        self.path = path
        self.state = state
        self.allocatedBytes = allocatedBytes
        self.itemCount = itemCount
    }
}

/// Measures `~/.Trash`. Never deletes anything. Other volumes' `.Trashes` are measured by `ExternalTrashSizer`.
public struct TrashSizer: Sendable {
    private let environment: PathEnvironment
    private let size: @Sendable (URL) async throws -> SizeReport

    public init(environment: PathEnvironment, sizer: FileSizer = FileSizer()) {
        self.environment = environment
        self.size = { try await sizer.size(of: $0) }
    }

    init(environment: PathEnvironment, size: @escaping @Sendable (URL) async throws -> SizeReport) {
        self.environment = environment
        self.size = size
    }

    public func measure() async throws -> TrashInfo {
        try await measure(path: environment.home + "/.Trash", volumeName: nil)
    }

    /// Measures one Trash directory; a missing directory counts as empty.
    func measure(path: String, volumeName: String?) async throws -> TrashInfo {
        do {
            let report = try await size(URL(fileURLWithPath: path, isDirectory: true))
            return TrashInfo(
                path: path, state: .measured, allocatedBytes: report.allocatedBytes,
                itemCount: (try? FileManager.default.contentsOfDirectory(atPath: path))?.count, volumeName: volumeName)
        } catch is CancellationError {
            throw CancellationError()
        } catch FileSizerError.rootNotFound {
            return TrashInfo(path: path, state: .measured, allocatedBytes: 0, itemCount: 0, volumeName: volumeName)
        } catch {
            return TrashInfo(path: path, state: .from(error: error), allocatedBytes: nil, itemCount: nil, volumeName: volumeName)
        }
    }
}

/// Measures `<volume>/.Trashes/<uid>` on every mounted volume other than the startup volume. Never deletes anything.
/// A volume with no Trash folder for this user (or one that can't be listed) contributes no row.
public struct ExternalTrashSizer: Sendable {
    private let volumesRoot: String
    private let uid: uid_t
    private let sizer: TrashSizer

    public init(environment: PathEnvironment, volumesRoot: String = "/Volumes", uid: uid_t = getuid(), sizer: FileSizer = FileSizer()) {
        self.volumesRoot = volumesRoot
        self.uid = uid
        self.sizer = TrashSizer(environment: environment, sizer: sizer)
    }

    init(environment: PathEnvironment, volumesRoot: String, uid: uid_t, size: @escaping @Sendable (URL) async throws -> SizeReport) {
        self.volumesRoot = volumesRoot
        self.uid = uid
        self.sizer = TrashSizer(environment: environment, size: size)
    }

    public func measure() async throws -> [TrashInfo] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: volumesRoot) else { return [] }
        var out: [TrashInfo] = []
        for name in names.sorted() where !name.hasPrefix(".") {
            let mount = volumesRoot + "/" + name
            // The startup volume appears in /Volumes as a symlink to "/"; its Trash is the home Trash.
            if (try? fm.destinationOfSymbolicLink(atPath: mount)) != nil { continue }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: mount, isDirectory: &isDir), isDir.boolValue else { continue }
            let trash = mount + "/.Trashes/\(uid)"
            // `.Trashes` itself is root-owned and listable; the per-user folder is absent until something was trashed there.
            guard fm.fileExists(atPath: trash) || Self.isPermissionDenied(trash) else { continue }
            try Task.checkCancellation()
            out.append(try await sizer.measure(path: trash, volumeName: name))
        }
        return out
    }

    private static func isPermissionDenied(_ path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) != 0 && errno == EPERM
    }
}
