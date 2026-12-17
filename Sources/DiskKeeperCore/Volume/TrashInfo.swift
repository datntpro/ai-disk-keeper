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
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: volumesRoot) else { return [] }
        let names2 = names.sorted().filter { !$0.hasPrefix(".") }
        try Task.checkCancellation()
        let results = try await withThrowingTaskGroup(of: (Int, TrashInfo?).self) { group in
            for (index, name) in names2.enumerated() {
                group.addTask { (index, try await measureVolume(named: name)) }
            }
            var out: [(Int, TrashInfo?)] = []
            for try await r in group { out.append(r) }
            return out
        }
        return results.sorted { $0.0 < $1.0 }.compactMap(\.1)
    }

    /// One volume, start to end (the probes of the mount and the sizing), raced against the timeout. A stuck syscall
    /// can't be cancelled, so the work runs unstructured and its late result is ignored: the caller never waits for it.
    private func measureVolume(named name: String) async throws -> TrashInfo? {
        let mount = volumesRoot + "/" + name
        let trash = mount + "/.Trashes/\(uid)"
        let work = self
        return try await Self.race(timeout: timeout,
                                   onTimeout: TrashInfo(path: trash, state: .unavailable(errno: ETIMEDOUT), allocatedBytes: nil,
                                                        itemCount: nil, volumeName: name)) {
            try await work.probeAndMeasure(mount: mount, trash: trash, name: name)
        }
    }

    private func probeAndMeasure(mount: String, trash: String, name: String) async throws -> TrashInfo? {
        let fm = FileManager.default
        // The startup volume appears in /Volumes as a symlink to "/"; its Trash is the home Trash.
        if (try? fm.destinationOfSymbolicLink(atPath: mount)) != nil { return nil }
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: mount, isDirectory: &isDir), isDir.boolValue else { return nil }
        // A network share can hang every stat below it: only local mounts are looked at.
        guard isLocal(mount) else { return nil }
        // `.Trashes` is traversable, not listable (mode 1333); both it and the per-user folder must be real
        // directories. A symlink there would make the item count and size come from somewhere else.
        guard Self.isRealDirectory(mount + "/.Trashes") else { return nil }
        // The per-user folder is absent until something was trashed there; EPERM means Full Disk Access is missing.
        guard Self.isRealDirectory(trash) || Self.isPermissionDenied(trash) else { return nil }
        try Task.checkCancellation()
        return try await sizer.measure(path: trash, volumeName: name)
    }

    /// Resumes with whichever finishes first: `work`, or the timer. `work` runs in its own unstructured task that is
    /// cancelled but never awaited, so a call stuck in the kernel can't hold the caller; its late result is dropped.
    static func race<T: Sendable>(timeout: Duration, onTimeout: T, work: @escaping @Sendable () async throws -> T) async throws -> T {
        let box = RaceBox<T>()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<T, Error>) in
                box.install(cont)
                let job = Task.detached { do { box.finish(.success(try await work())) } catch { box.finish(.failure(error)) } }
                let timer = Task.detached {
                    try? await Task.sleep(for: timeout)
                    box.finish(.success(onTimeout))
                }
                box.setTasks(job, timer)
            }
        } onCancel: {
            box.finish(.failure(CancellationError()))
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

/// Hands a result to a continuation exactly once; later results (a late measurement, the timer) are dropped.
private final class RaceBox<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?
    private var pending: Result<T, Error>?
    private var finished = false
    private var tasks: [Task<Void, Never>] = []

    /// A result that arrived before the continuation existed (cancellation) is delivered right away.
    func install(_ c: CheckedContinuation<T, Error>) {
        lock.lock()
        let early = pending
        if early == nil { continuation = c }
        lock.unlock()
        if let early { c.resume(with: early) }
    }

    func setTasks(_ job: Task<Void, Never>, _ timer: Task<Void, Never>) {
        lock.lock()
        tasks = [job, timer]
        let done = finished
        lock.unlock()
        if done { job.cancel(); timer.cancel() }
    }

    func finish(_ result: Result<T, Error>) {
        lock.lock()
        guard !finished else { lock.unlock(); return }
        finished = true
        let c = continuation
        if c == nil { pending = result }
        let t = tasks
        lock.unlock()
        for task in t { task.cancel() }
        c?.resume(with: result)
    }
}
