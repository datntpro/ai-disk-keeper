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

/// Measures `<volume>/.Trashes/<uid>` on every mounted local volume other than the startup volume. Never deletes anything.
/// A volume with no real Trash folder for this user (or one that can't be read) contributes no row; a volume that takes
/// longer than `timeout` gets an "unavailable" row, so one slow disk never holds up the others or the Storage screen.
public struct ExternalTrashSizer: Sendable {
    private let volumesRoot: String
    private let uid: uid_t
    private let sizer: TrashSizer
    private let timeout: Duration
    private let isLocal: @Sendable (String) -> Bool

    public init(environment: PathEnvironment, volumesRoot: String = "/Volumes", uid: uid_t = getuid(), sizer: FileSizer = FileSizer()) {
        self.volumesRoot = volumesRoot
        self.uid = uid
        self.sizer = TrashSizer(environment: environment, sizer: sizer)
        self.timeout = Self.defaultTimeout
        self.isLocal = Self.isLocalMount
    }

    init(environment: PathEnvironment, volumesRoot: String, uid: uid_t, timeout: Duration = ExternalTrashSizer.defaultTimeout,
         isLocal: @escaping @Sendable (String) -> Bool = ExternalTrashSizer.isLocalMount,
         size: @escaping @Sendable (URL) async throws -> SizeReport) {
        self.volumesRoot = volumesRoot
        self.uid = uid
        self.sizer = TrashSizer(environment: environment, size: size)
        self.timeout = timeout
        self.isLocal = isLocal
    }

    static let defaultTimeout: Duration = .seconds(5)

    public func measure() async throws -> [TrashInfo] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: volumesRoot) else { return [] }
        var candidates: [(name: String, trash: String)] = []
        for name in names.sorted() where !name.hasPrefix(".") {
            let mount = volumesRoot + "/" + name
            // The startup volume appears in /Volumes as a symlink to "/"; its Trash is the home Trash.
            if (try? fm.destinationOfSymbolicLink(atPath: mount)) != nil { continue }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: mount, isDirectory: &isDir), isDir.boolValue else { continue }
            // A network share can hang every stat below it: only local mounts are looked at.
            guard isLocal(mount) else { continue }
            // `.Trashes` is traversable, not listable (mode 1333); both it and the per-user folder must be real
            // directories. A symlink there would make the item count and size come from somewhere else.
            let trash = mount + "/.Trashes/\(uid)"
            guard Self.isRealDirectory(mount + "/.Trashes") else { continue }
            // The per-user folder is absent until something was trashed there; EPERM means Full Disk Access is missing.
            guard Self.isRealDirectory(trash) || Self.isPermissionDenied(trash) else { continue }
            candidates.append((name, trash))
        }
        try Task.checkCancellation()
        let sizer = sizer
        let timeout = timeout
        // One task per volume: each is raced against the timeout, results are put back in name order.
        let results = try await withThrowingTaskGroup(of: (Int, TrashInfo).self) { group in
            for (index, c) in candidates.enumerated() {
                group.addTask { (index, try await Self.measureWithTimeout(sizer, path: c.trash, volumeName: c.name, timeout: timeout)) }
            }
            var out: [(Int, TrashInfo)] = []
            for try await r in group { out.append(r) }
            return out
        }
        return results.sorted { $0.0 < $1.0 }.map(\.1)
    }

    private static func measureWithTimeout(_ sizer: TrashSizer, path: String, volumeName: String, timeout: Duration) async throws -> TrashInfo {
        try await withThrowingTaskGroup(of: TrashInfo.self) { group in
            group.addTask { try await sizer.measure(path: path, volumeName: volumeName) }
            group.addTask {
                try await Task.sleep(for: timeout)
                return TrashInfo(path: path, state: .unavailable(errno: ETIMEDOUT), allocatedBytes: nil, itemCount: nil, volumeName: volumeName)
            }
            defer { group.cancelAll() }
            return try await group.next()!
        }
    }

    /// `statfs` says the mount is on a local device (MNT_LOCAL); unknown counts as not local.
    @Sendable static func isLocalMount(_ path: String) -> Bool {
        var fs = statfs()
        return statfs(path, &fs) == 0 && (fs.f_flags & UInt32(MNT_LOCAL)) != 0
    }

    private static func isRealDirectory(_ path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR
    }

    private static func isPermissionDenied(_ path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) != 0 && errno == EPERM
    }
}
