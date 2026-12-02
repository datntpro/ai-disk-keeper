import DiskKeeperCore
import Foundation
import Observation

/// State of the Cleanup History screen. Read-only over `audit.jsonl`: this model never writes the log.
@MainActor @Observable
final class HistoryModel {
    enum Phase: Equatable { case idle, loading, ready, failed(String) }

    private(set) var phase: Phase = .idle
    private(set) var history: AuditHistory = .empty
    var selectedRunID: UUID?
    enum Filter: Hashable { case all, processes }
    var filter: Filter = .all
    var finder: any FinderRevealing = SystemFinder()
    var restoredMessage: String?
    var restoreError: String?
    private(set) var isRestoring = false

    let logURL: URL
    private let uid: uid_t
    private let trashRoots: [String]
    private let archiveRoot: String
    @ObservationIgnored private let exists: (String) -> Bool
    @ObservationIgnored private let load: @Sendable (URL) throws -> AuditHistory
    @ObservationIgnored private let restoreHandler: (@Sendable (AuditRecord) async throws -> RestoreResult)?

    init(logURL: URL, home: String, uid: uid_t = getuid(),
         archiveRoot: String? = nil,
         exists: @escaping (String) -> Bool = HistoryModel.lstatExists,
         load: @escaping @Sendable (URL) throws -> AuditHistory = { try AuditHistoryReader.read($0) },
         restoreHandler: (@Sendable (AuditRecord) async throws -> RestoreResult)? = nil) {
        self.logURL = logURL
        self.uid = uid
        self.trashRoots = [home + "/.Trash", "/.Trashes/\(uid)"]
        self.archiveRoot = archiveRoot ?? (home + "/Library/Application Support/AIDiskKeeper/Archives")
        self.exists = exists
        self.load = load
        self.restoreHandler = restoreHandler
    }

    var lifetimeReclaimed: Int64 { history.lifetimeReclaimed }
    var runs: [AuditRun] { filter == .processes ? history.runs.filter { $0.kind == .processControl } : history.runs }
    var selectedRun: AuditRun? { runs.first { $0.id == selectedRunID } }

    func refresh() async {
        if phase != .ready { phase = .loading }
        let url = logURL, load = load
        do {
            let h = try await Task.detached(priority: .utility) { try load(url) }.value
            history = h
            if let id = selectedRunID, !h.runs.contains(where: { $0.id == id }) { selectedRunID = nil }
            phase = .ready
        } catch {
            phase = .failed(ErrorCopy.message(loc("err.history.load", "Couldn't read the cleanup history."), error))
        }
    }

    /// Enabled only when the item sits in a Trash and exists right now (lstat, never following a symlink).
    func canRevealInTrash(_ record: AuditRecord) -> Bool {
        guard let p = record.trashPath, isInsideTrash(p) else { return false }
        return exists(p)
    }

    func isInsideTrash(_ path: String) -> Bool {
        guard path.hasPrefix("/"), !path.split(separator: "/").contains("..") else { return false }
        if trashRoots.contains(where: { path.hasPrefix($0 + "/") }) { return true }
        // Other volumes: /Volumes/<name>/.Trashes/<uid>/…
        let parts = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        return parts.count > 4 && parts[0] == "Volumes" && parts[2] == ".Trashes" && parts[3] == String(uid)
    }

    func revealInTrash(_ record: AuditRecord) {
        guard canRevealInTrash(record), let p = record.trashPath else { return }
        finder.reveal(URL(fileURLWithPath: p))
    }

    func revealLog() { finder.reveal(logURL) }

    func isInsideArchives(_ path: String) -> Bool {
        guard path.hasPrefix("/"), !path.split(separator: "/").contains("..") else { return false }
        let root = archiveRoot.hasSuffix("/") ? String(archiveRoot.dropLast()) : archiveRoot
        return path.hasPrefix(root + "/")
    }

    func isAlreadyRestored(_ archivePath: String) -> Bool {
        history.entries.contains {
            guard case .cleanup(let r) = $0, r.result == "restored", let ap = r.archivePath else { return false }
            return ap == archivePath
        }
    }

    func canRestore(_ record: AuditRecord) -> Bool {
        guard !isRestoring, record.result == "archived", let p = record.archivePath, isInsideArchives(p) else { return false }
        guard !isAlreadyRestored(p) else { return false }
        return exists(p)
    }

    func restoreHelp(_ record: AuditRecord) -> String {
        guard let p = record.archivePath else { return "" }
        if isAlreadyRestored(p) { return LogArchiveCopy.alreadyRestored }
        if !exists(p) { return LogArchiveCopy.archiveMissing }
        return ""
    }

    func restore(_ record: AuditRecord) async {
        guard let restoreHandler, canRestore(record) else { return }
        isRestoring = true
        defer { isRestoring = false }
        restoredMessage = nil
        restoreError = nil
        do {
            let res = try await restoreHandler(record)
            restoredMessage = LogArchiveCopy.restoredTo(res.restoredPath)
            await refresh()
        } catch RestoreError.destinationExists {
            restoreError = LogArchiveCopy.restoreExists
        } catch {
            restoreError = ErrorCopy.message(loc("err.history.restore", "Couldn't restore this item."), error)
        }
    }

    func csv() -> String { AuditCSV.export(history) }
    /// UTF-8 with a BOM, so Excel reads non-ASCII paths correctly (Numbers ignores it).
    func csvData() -> Data { Data(("\u{FEFF}" + csv()).utf8) }

    nonisolated static func lstatExists(_ path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) == 0
    }
}
