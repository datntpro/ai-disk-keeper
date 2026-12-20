import Darwin
import Foundation

public enum DiagnosticStoreError: Error, Equatable, Sendable {
    /// The folder or a file is a symlink, not owned by the user, or its permissions could not be tightened.
    case unsafeLocation(String)
    case writeFailed(String)
}

/// One report as read back from the folder.
public struct StoredDiagnostic: Sendable, Equatable, Identifiable {
    public let fileName: String
    public let report: DiagnosticReport
    /// The file's bytes, as stored (what Copy and Save to File put out).
    public let rawJSON: String
    public var id: String { fileName }
}

/// The only place crash and hang reports touch the disk: `<Application Support>/AIDiskKeeper/Diagnostics`.
///
/// Safety rules, all enforced here:
/// - the folder is created 0700; an existing folder with wider permissions is tightened, and if that fails nothing is written;
/// - files are 0600, written to a temporary name and renamed into place (a failed write leaves no half file);
/// - a symlinked folder or file is never written, read or deleted through (`lstat`, `O_NOFOLLOW`);
/// - only regular files named `<utc>-<crash|hang>-<rand>.json` are ever listed or deleted; any other file is left alone;
/// - file names are made by the app, never from payload data.
public struct ReportStore: Sendable {
    public static let maxReports = 20
    public static let maxTotalBytes = 2 * 1024 * 1024
    public static let maxReportBytes = 256 * 1024
    public static let maxAge: TimeInterval = 90 * 86_400

    public let directory: URL
    private let clock: @Sendable () -> Date

    public init(directory: URL, clock: @escaping @Sendable () -> Date = { Date() }) {
        self.directory = directory
        self.clock = clock
    }

    public static func defaultDirectory(environment: PathEnvironment) -> URL {
        URL(fileURLWithPath: environment.applicationSupport + "/AIDiskKeeper/Diagnostics", isDirectory: true)
    }

    // MARK: Names

    private static let namePattern = try! NSRegularExpression(pattern: "^(\\d{8}T\\d{6}Z)-(crash|hang)-([0-9a-f]{8})\\.json$")

    private static let tempPattern = try! NSRegularExpression(pattern: "^\\.tmp-[0-9a-f]{8}$")

    /// Leftover of an interrupted write.
    static func isTempName(_ name: String) -> Bool {
        tempPattern.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil
    }

    static func isReportName(_ name: String) -> Bool {
        namePattern.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil
    }

    private static func utcStamp(_ d: Date) -> String {
        var t = tm()
        var secs = time_t(d.timeIntervalSince1970.rounded(.down))
        gmtime_r(&secs, &t)
        return String(format: "%04d%02d%02dT%02d%02d%02dZ", Int(t.tm_year) + 1900, Int(t.tm_mon) + 1, Int(t.tm_mday),
                      Int(t.tm_hour), Int(t.tm_min), Int(t.tm_sec))
    }

    private static func date(fromName name: String) -> Date? {
        guard name.count >= 16 else { return nil }
        var t = tm()
        let stamp = String(name.prefix(16))
        guard strptime(stamp, "%Y%m%dT%H%M%SZ", &t) != nil else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(timegm(&t)))
    }

    // MARK: Folder safety

    private func lstatInfo(_ path: String) -> stat? {
        var st = stat()
        return lstat(path, &st) == 0 ? st : nil
    }

    /// Returns nil when the folder does not exist; throws when it is unsafe.
    private func checkedDirectory(create: Bool) throws -> Bool {
        let path = directory.path
        if lstatInfo(path) == nil {
            guard create else { return false }
            do {
                try FileManager.default.createDirectory(at: directory.deletingLastPathComponent(), withIntermediateDirectories: true)
                if mkdir(path, 0o700) != 0 && errno != EEXIST { throw DiagnosticStoreError.writeFailed("mkdir: \(errno)") }
            } catch let e as DiagnosticStoreError { throw e } catch { throw DiagnosticStoreError.writeFailed("\(error)") }
        }
        guard var st = lstatInfo(path) else { return false }
        guard (st.st_mode & S_IFMT) == S_IFDIR else { throw DiagnosticStoreError.unsafeLocation("not a folder (or a symlink)") }
        guard st.st_uid == getuid() else { throw DiagnosticStoreError.unsafeLocation("not owned by the user") }
        if st.st_mode & 0o077 != 0 {
            guard create else { throw DiagnosticStoreError.unsafeLocation("permissions too wide") }
            if chmod(path, 0o700) != 0 { throw DiagnosticStoreError.unsafeLocation("cannot tighten permissions") }
            st = lstatInfo(path) ?? st
            guard (st.st_mode & S_IFMT) == S_IFDIR, st.st_mode & 0o077 == 0 else {
                throw DiagnosticStoreError.unsafeLocation("cannot tighten permissions")
            }
        }
        return true
    }

    /// Names of regular, non-symlink files with a report name, directly in the folder.
    private func reportNames() -> [String] {
        guard (try? checkedDirectory(create: false)) == true,
              let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return [] }
        return names.filter { Self.isReportName($0) }.filter {
            guard let st = lstatInfo(directory.appendingPathComponent($0).path) else { return false }
            return (st.st_mode & S_IFMT) == S_IFREG
        }
    }

    private func read(_ name: String) -> Data? {
        let path = directory.appendingPathComponent(name).path
        let fd = open(path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_size <= Int64(Self.maxReportBytes * 2) else { return nil }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while true {
            let n = Darwin.read(fd, &buffer, buffer.count)
            if n < 0 { return nil }
            if n == 0 { break }
            data.append(buffer, count: n)
        }
        return data
    }

    // MARK: Reading

    /// Newest first. Corrupt or empty files are skipped (Delete All still removes them).
    public func list() -> [StoredDiagnostic] {
        let decoder = DiskKeeperJSON.makeDecoder()
        return reportNames().compactMap { name -> (Date, StoredDiagnostic)? in
            guard let data = read(name), let report = try? decoder.decode(DiagnosticReport.self, from: data),
                  let text = String(data: data, encoding: .utf8) else { return nil }
            return (Self.date(fromName: name) ?? report.date, StoredDiagnostic(fileName: name, report: report, rawJSON: text))
        }
        .sorted { ($0.0, $0.1.fileName) > ($1.0, $1.1.fileName) }
        .map(\.1)
    }

    /// The number shown in "Review reports (N)": every well-formed report file.
    public func count() -> Int { list().count }

    // MARK: Writing

    /// Stores `report` and then applies the caps. The new report is never the one evicted. Returns its file name.
    @discardableResult
    public func save(_ report: DiagnosticReport) throws -> String {
        let (final, data) = Self.fit(report)
        _ = try checkedDirectory(create: true)
        let name = "\(Self.utcStamp(final.date))-\(final.kind.rawValue)-\(Self.randomSuffix()).json"
        let target = directory.appendingPathComponent(name).path
        guard lstatInfo(target) == nil else { throw DiagnosticStoreError.writeFailed("name collision") }
        let temp = directory.appendingPathComponent(".tmp-\(Self.randomSuffix())").path
        let fd = open(temp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw DiagnosticStoreError.writeFailed("open: \(errno)") }
        var ok = true
        data.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let n = write(fd, raw.baseAddress! + offset, raw.count - offset)
                if n <= 0 { ok = false; break }
                offset += n
            }
        }
        if ok { ok = fsync(fd) == 0 }
        close(fd)
        guard ok, rename(temp, target) == 0 else {
            unlink(temp)
            throw DiagnosticStoreError.writeFailed("write: \(errno)")
        }
        prune(keeping: name)
        return name
    }

    /// Encodes `report`; a report over the per-file cap is shrunk step by step (and flagged `truncated`).
    static func fit(_ report: DiagnosticReport) -> (DiagnosticReport, Data) {
        let encoder = DiskKeeperJSON.makeEncoder(pretty: true)
        encoder.outputFormatting.insert(.withoutEscapingSlashes)
        var current = report
        func encode(_ r: DiagnosticReport) -> Data { (try? encoder.encode(r)) ?? Data() }
        var data = encode(current)
        guard data.count > maxReportBytes, let payload = report.payload else { return (current, data) }
        current.truncated = true
        for (s, a, d) in [(4096, 200, 40), (1024, 60, 30), (256, 20, 20), (128, 8, 12), (64, 3, 8)] {
            current.payload = payload.shrunk(maxString: s, maxArray: a, maxDepth: d)
            data = encode(current)
            if data.count <= maxReportBytes { return (current, data) }
        }
        current.payload = nil
        return (current, encode(current))
    }

    private static func randomSuffix() -> String {
        String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8)).lowercased()
    }

    // MARK: Caps

    /// Removes interrupted-write leftovers (`.tmp-<rand>`, regular files only) older than `olderThan` seconds.
    private func removeStaleTemps(olderThan: TimeInterval) {
        guard (try? checkedDirectory(create: false)) == true,
              let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return }
        let now = clock()
        for name in names where Self.isTempName(name) {
            let path = directory.appendingPathComponent(name).path
            guard let st = lstatInfo(path), (st.st_mode & S_IFMT) == S_IFREG else { continue }
            if olderThan > 0, now.timeIntervalSince1970 - TimeInterval(st.st_mtimespec.tv_sec) < olderThan { continue }
            unlink(path)
        }
    }

    /// Removes reports older than 90 days, then the oldest until there are at most 20 and at most 2 MB.
    /// `keeping` (the report just written) is never removed.
    public func prune(keeping: String? = nil) {
        removeStaleTemps(olderThan: 3600)
        let now = clock()
        var entries: [(name: String, date: Date, size: Int)] = reportNames().compactMap { name in
            guard let st = lstatInfo(directory.appendingPathComponent(name).path) else { return nil }
            return (name, Self.date(fromName: name) ?? now, Int(st.st_size))
        }
        entries.sort { ($0.date, $0.name) < ($1.date, $1.name) }   // oldest first
        for e in entries where e.name != keeping && now.timeIntervalSince(e.date) > Self.maxAge { removeFile(e.name) }
        entries = entries.filter { now.timeIntervalSince($0.date) <= Self.maxAge || $0.name == keeping }
        var total = entries.reduce(0) { $0 + $1.size }
        var count = entries.count
        for e in entries where e.name != keeping {
            if count <= Self.maxReports && total <= Self.maxTotalBytes { break }
            removeFile(e.name)
            count -= 1
            total -= e.size
        }
    }

    // MARK: Deleting

    private func removeFile(_ name: String) {
        guard Self.isReportName(name),
              let st = lstatInfo(directory.appendingPathComponent(name).path), (st.st_mode & S_IFMT) == S_IFREG else { return }
        unlink(directory.appendingPathComponent(name).path)
    }

    /// Deletes one report. A name that is not a report name, or a symlink, is ignored.
    public func delete(_ fileName: String) {
        guard (try? checkedDirectory(create: false)) == true else { return }
        removeFile(fileName)
    }

    /// Deletes every report file (including corrupt or empty ones), then the folder when nothing else is in it.
    public func deleteAll() {
        guard (try? checkedDirectory(create: false)) == true else { return }
        for name in reportNames() { removeFile(name) }
        removeStaleTemps(olderThan: 0)
        rmdir(directory.path)   // fails harmlessly when unknown files are left
    }
}
