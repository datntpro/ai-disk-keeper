import Darwin
import Foundation

/// One archived file recorded in `$APP_SUPPORT/AIDiskKeeper/Archives/manifest.jsonl`.
public struct LogArchiveManifestEntry: Codable, Sendable, Hashable, Identifiable {
    public let id: UUID
    public let originalPath: String
    public let archivePath: String
    public let size: Int64
    public let mtime: Date
    public let sha256Original: String
    public let sha256Archive: String
    public let archivedAt: Date
    public let runID: UUID
    public var restoredAt: Date?
    public var restoredPath: String?

    public init(id: UUID = UUID(),
                originalPath: String,
                archivePath: String,
                size: Int64,
                mtime: Date,
                sha256Original: String,
                sha256Archive: String,
                archivedAt: Date,
                runID: UUID,
                restoredAt: Date? = nil,
                restoredPath: String? = nil) {
        self.id = id
        self.originalPath = originalPath
        self.archivePath = archivePath
        self.size = size
        self.mtime = mtime
        self.sha256Original = sha256Original
        self.sha256Archive = sha256Archive
        self.archivedAt = archivedAt
        self.runID = runID
        self.restoredAt = restoredAt
        self.restoredPath = restoredPath
    }
}

private struct LogArchiveRestoreMarker: Codable, Sendable {
    let kind: String
    let archivePath: String
    let restoredPath: String
    let restoredAt: Date
}

/// Ordered, append-only JSON Lines manifest for archived session logs. Tolerates corrupt lines on read.
public actor LogArchiveManifest {
    public let fileURL: URL
    private let userID: uid_t

    public init(fileURL: URL, userID: uid_t = getuid()) {
        self.fileURL = fileURL
        self.userID = userID
    }

    public static func defaultURL(environment: PathEnvironment) -> URL {
        URL(fileURLWithPath: environment.applicationSupport + "/AIDiskKeeper/Archives/manifest.jsonl")
    }

    public func append(_ entry: LogArchiveManifestEntry) throws {
        try appendJSONLine(entry)
    }

    public func markRestored(archivePath: String, restoredPath: String, at date: Date = Date()) throws {
        let marker = LogArchiveRestoreMarker(kind: "restored", archivePath: archivePath,
                                             restoredPath: restoredPath, restoredAt: date)
        try appendJSONLine(marker)
    }

    public func entries() throws -> [LogArchiveManifestEntry] {
        try Self.read(fileURL)
    }

    public func entry(forArchivePath archivePath: String) throws -> LogArchiveManifestEntry? {
        let key = PathCanonicalizer.key(archivePath)
        return try Self.read(fileURL).last { PathCanonicalizer.key($0.archivePath) == key }
    }

    /// Reads all valid entries, skipping malformed lines and folding any `"kind": "restored"` markers.
    public static func read(_ url: URL) throws -> [LogArchiveManifestEntry] {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch let e as CocoaError where e.code == .fileReadNoSuchFile {
            return []
        } catch let e as NSError where e.domain == NSPOSIXErrorDomain && e.code == ENOENT {
            return []
        }
        return parse(data)
    }

    static func parse(_ data: Data) -> [LogArchiveManifestEntry] {
        struct Probe: Decodable { let kind: String? }
        let decoder = DiskKeeperJSON.makeDecoder()
        var entries: [LogArchiveManifestEntry] = []
        var markers: [LogArchiveRestoreMarker] = []
        for raw in data.split(separator: 0x0A, omittingEmptySubsequences: true) {
            let line = Data(raw)
            guard let probe = try? decoder.decode(Probe.self, from: line) else { continue }
            if probe.kind == "restored" {
                if let m = try? decoder.decode(LogArchiveRestoreMarker.self, from: line) { markers.append(m) }
            } else if probe.kind == nil {
                if let e = try? decoder.decode(LogArchiveManifestEntry.self, from: line) { entries.append(e) }
            }
        }
        for m in markers {
            if let idx = entries.lastIndex(where: { $0.archivePath == m.archivePath && $0.restoredAt == nil }) {
                entries[idx].restoredAt = m.restoredAt
                entries[idx].restoredPath = m.restoredPath
            }
        }
        return entries
    }

    private func appendJSONLine<T: Encodable>(_ value: T) throws {
        let parent = fileURL.deletingLastPathComponent()
        try Self.ensureSecureDirectory(parent, userID: userID)
        let fd = Darwin.open(fileURL.path, O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw AuditLogError.posix("open \(fileURL.path)", errno) }
        defer { _ = Darwin.close(fd) }

        var st = stat()
        guard fstat(fd, &st) == 0 else { throw AuditLogError.posix("fstat \(fileURL.path)", errno) }
        guard (st.st_mode & S_IFMT) == S_IFREG, st.st_nlink == 1, st.st_uid == userID, (st.st_mode & 0o077) == 0 else {
            throw AuditLogError.unsafePath(fileURL.path)
        }

        var line = try DiskKeeperJSON.makeEncoder().encode(value)
        line.append(0x0A)
        try line.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let n = Darwin.write(fd, raw.baseAddress! + offset, raw.count - offset)
                if n < 0 {
                    if errno == EINTR { continue }
                    throw AuditLogError.posix("write", errno)
                }
                offset += n
            }
        }
        guard fsync(fd) == 0 else { throw AuditLogError.posix("fsync", errno) }
    }

    static func ensureSecureDirectory(_ dir: URL, userID: uid_t) throws {
        let path = PathNormalization.lexical(dir.path)
        var st = stat()
        if lstat(path, &st) != 0 {
            guard errno == ENOENT else { throw AuditLogError.posix("lstat \(path)", errno) }
            try FileManager.default.createDirectory(
                at: URL(fileURLWithPath: path), withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            guard lstat(path, &st) == 0 else { throw AuditLogError.posix("lstat \(path)", errno) }
        }
        guard (st.st_mode & S_IFMT) == S_IFDIR, st.st_uid == userID else {
            throw AuditLogError.unsafePath(path)
        }
    }
}
