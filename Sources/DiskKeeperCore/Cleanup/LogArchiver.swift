import Darwin
import Foundation

public enum RestoreConflictPolicy: Sendable {
    case refuse
    case writeRestoredSibling
}

public struct RestoreResult: Sendable, Equatable {
    public let restoredPath: String
    public let archivePath: String
    public let bytes: Int64
    public let sha256: String

    public init(restoredPath: String, archivePath: String, bytes: Int64, sha256: String) {
        self.restoredPath = restoredPath
        self.archivePath = archivePath
        self.bytes = bytes
        self.sha256 = sha256
    }
}

public enum RestoreError: Error, Equatable, Sendable {
    case archiveNotFound(String)
    case invalidArchivePath(String)
    case archiveIsSymlink(String)
    case destinationExists(String)
    case unsafeDestination(String)
    case verificationFailed(String)
    case manifestMissing(String)
    case io(String)
}

/// Streams agent session logs into verified `.gz` archives under `$APP_SUPPORT/AIDiskKeeper/Archives`,
/// records a manifest and an `intent` audit line before unlinking each original, and supports non-overwriting restore.
public final class LogArchiver: @unchecked Sendable {
    public static let freeSpaceHeadroomBytes: Int64 = 1_000_000_000
    private static let sampleSizeBytes = 1_048_576
    private static let datalessFlag = UInt32(SF_DATALESS)

    public struct StatResult: Sendable {
        public let errno: Int32
        public let stat: Darwin.stat
        public init(errno: Int32, stat: Darwin.stat) {
            self.errno = errno
            self.stat = stat
        }
    }

    public let environment: PathEnvironment
    public let pathGuard: ProtectedPaths?
    public let volumeInfo: any VolumeInfoProviding
    public let manifest: LogArchiveManifest
    public let auditLog: AuditLog
    public let userID: uid_t
    private let statFile: @Sendable (String) -> StatResult
    private let now: @Sendable () -> Date

    /// TEST-ONLY hooks for fault-injection tests.
    var afterPartialWrite: (@Sendable (URL) throws -> Void)?
    var beforeUnlink: (@Sendable (String) throws -> Void)?

    public init(environment: PathEnvironment,
                pathGuard: ProtectedPaths? = nil,
                volumeInfo: any VolumeInfoProviding = LiveVolumeInfoProvider(),
                manifest: LogArchiveManifest? = nil,
                auditLog: AuditLog? = nil,
                userID: uid_t = getuid(),
                statFile: (@Sendable (String) -> StatResult)? = nil,
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.environment = environment
        self.pathGuard = pathGuard
        self.volumeInfo = volumeInfo
        self.manifest = manifest ?? LogArchiveManifest(fileURL: LogArchiveManifest.defaultURL(environment: environment), userID: userID)
        self.auditLog = auditLog ?? AuditLog(fileURL: AuditLog.defaultURL(environment: environment))
        self.userID = userID
        self.statFile = statFile ?? { path in
            var st = Darwin.stat()
            let rc = Darwin.lstat(path, &st)
            return StatResult(errno: rc == 0 ? 0 : Darwin.errno, stat: st)
        }
        self.now = now
    }

    public static func archiveRootURL(environment: PathEnvironment) -> URL {
        URL(fileURLWithPath: environment.applicationSupport + "/AIDiskKeeper/Archives", isDirectory: true)
    }

    // MARK: Size estimation (plan time)

    /// Samples up to 1 MiB (never materializing dataless files) and scales `fallbackSize`; falls back to 0.3×.
    public func estimatedArchiveBytes(for itemPath: String, fallbackSize: Int64) -> Int64 {
        guard fallbackSize > 0 else { return 0 }
        return Self.withNoDatalessMaterialize {
            guard let samplePath = firstRegularSampleFile(at: itemPath),
                  let ratio = sampleCompressionRatio(at: samplePath) else {
                return max(0, Int64(Double(fallbackSize) * 0.3))
            }
            return max(0, Int64(Double(fallbackSize) * ratio))
        }
    }

    /// True if the item (or any file directly inside if a regular-file item) has `SF_DATALESS`.
    func isDatalessItem(at path: String) -> Bool {
        let sr = statFile(path)
        guard sr.errno == 0 else { return false }
        if (sr.stat.st_flags & Self.datalessFlag) != 0 { return true }
        return false
    }

    // MARK: Archive execution

    struct ArchiveRunResult: Sendable {
        let outcome: CleanupOutcome
        let archivePath: String?
        let sha256: String?
        let intentID: UUID?
        let wrotePerFileAudit: Bool
    }

    func archiveItem(_ entry: CleanupPlanEntry, runID: UUID) async -> ArchiveRunResult {
        let item = entry.item
        let rootStat = statFile(item.path)
        guard rootStat.errno == 0 else {
            let b: CleanupBlocker = (rootStat.errno == ENOENT || rootStat.errno == ENOTDIR) ? .missing : .sizingFailed("lstat errno \(rootStat.errno)")
            return ArchiveRunResult(outcome: .skipped([b]), archivePath: nil, sha256: nil, intentID: nil, wrotePerFileAudit: false)
        }
        let kind = rootStat.stat.st_mode & S_IFMT
        if kind == S_IFLNK {
            return ArchiveRunResult(outcome: .skipped([.isSymlink]), archivePath: nil, sha256: nil, intentID: nil, wrotePerFileAudit: false)
        }
        if (rootStat.stat.st_flags & Self.datalessFlag) != 0 {
            return ArchiveRunResult(outcome: .skipped([.datalessFile]), archivePath: nil, sha256: nil, intentID: nil, wrotePerFileAudit: false)
        }
        if let expected = entry.fingerprint {
            let actualKind: ItemFingerprint.Kind = kind == S_IFDIR ? .directory : (kind == S_IFREG ? .file : .other)
            if Int32(truncatingIfNeeded: rootStat.stat.st_dev) != expected.device
                || UInt64(rootStat.stat.st_ino) != expected.inode
                || actualKind != expected.kind {
                return ArchiveRunResult(outcome: .skipped([.identityChanged]), archivePath: nil, sha256: nil, intentID: nil, wrotePerFileAudit: false)
            }
        }

        guard let rel = LogArchivePolicy.archiveRelativePath(for: item.path, ruleID: item.ruleID, environment: environment) else {
            return ArchiveRunResult(outcome: .skipped([.notCompressible]), archivePath: nil, sha256: nil, intentID: nil, wrotePerFileAudit: false)
        }

        if kind == S_IFREG {
            let ext = URL(fileURLWithPath: item.path).pathExtension.lowercased()
            guard ext == "jsonl" || ext == "json" else {
                return ArchiveRunResult(outcome: .skipped([.notCompressible]), archivePath: nil, sha256: nil, intentID: nil, wrotePerFileAudit: false)
            }
            let r = await archiveSingleFile(
                filePath: item.path,
                fileStat: rootStat.stat,
                tool: rel.tool,
                relativePath: rel.relativePath,
                entry: entry,
                runID: runID,
                writeOutcomeToAudit: false
            )
            return ArchiveRunResult(outcome: r.outcome, archivePath: r.archivePath, sha256: r.sha256,
                                    intentID: r.intentID, wrotePerFileAudit: r.wroteAudit)
        }

        guard kind == S_IFDIR else {
            return ArchiveRunResult(outcome: .skipped([.notCompressible]), archivePath: nil, sha256: nil, intentID: nil, wrotePerFileAudit: false)
        }

        return await archiveDirectory(item: item, rootRel: rel, entry: entry, runID: runID)
    }

    private func archiveDirectory(item: ScanItem, rootRel: (tool: String, relativePath: String),
                                  entry: CleanupPlanEntry, runID: UUID) async -> ArchiveRunResult {
        let collected = collectDirectoryFiles(rootPath: item.path, baseRelative: rootRel.relativePath)
        if let blocker = collected.blockingError {
            return ArchiveRunResult(outcome: .skipped([blocker]), archivePath: nil, sha256: nil, intentID: nil, wrotePerFileAudit: false)
        }
        var datalessSkipped = collected.datalessPaths.count
        var archivedCount = 0
        var lastFailure: CleanupOutcome?

        for datalessPath in collected.datalessPaths {
            try? await auditLog.appendStandalone(AuditRecord(
                timestamp: now(), runID: runID, itemID: item.id, path: datalessPath, bytes: 0,
                action: .compress, result: "skipped", trashPath: nil, ruleID: item.ruleID,
                tool: item.tool, reasons: [CleanupBlocker.datalessFile.auditReason], error: nil
            ))
        }

        for file in collected.files {
            let r = await archiveSingleFile(
                filePath: file.path,
                fileStat: file.stat,
                tool: rootRel.tool,
                relativePath: file.relativePath,
                entry: entry,
                runID: runID,
                writeOutcomeToAudit: true
            )
            switch r.outcome {
            case .archived:
                archivedCount += 1
            case .skipped(let blockers):
                if blockers.contains(.datalessFile) { datalessSkipped += 1 }
                else if lastFailure == nil { lastFailure = r.outcome }
            case .failed:
                if lastFailure == nil { lastFailure = r.outcome }
            default:
                break
            }
        }

        // Remove empty subdirectories bottom-up, then the item dir itself using `rmdir` only (never recursive).
        if datalessSkipped == 0 && lastFailure == nil {
            for dir in collected.subdirs.sorted(by: { $0.count > $1.count }) {
                _ = Darwin.rmdir(dir)
            }
            _ = Darwin.rmdir(item.path)
        }

        let archiveDir = Self.archiveRootURL(environment: environment)
            .appendingPathComponent(rootRel.tool, isDirectory: true)
            .appendingPathComponent(rootRel.relativePath, isDirectory: true).path

        if let lastFailure {
            return ArchiveRunResult(outcome: lastFailure, archivePath: archiveDir, sha256: nil, intentID: nil, wrotePerFileAudit: archivedCount > 0)
        }
        if datalessSkipped > 0 {
            return ArchiveRunResult(outcome: .skipped([.datalessFile]), archivePath: archiveDir, sha256: nil, intentID: nil, wrotePerFileAudit: true)
        }
        if archivedCount == 0 {
            return ArchiveRunResult(outcome: .skipped([.notCompressible]), archivePath: nil, sha256: nil, intentID: nil, wrotePerFileAudit: false)
        }
        return ArchiveRunResult(outcome: .archived(archivePath: archiveDir), archivePath: archiveDir, sha256: nil, intentID: nil, wrotePerFileAudit: true)
    }

    private struct SingleFileResult {
        let outcome: CleanupOutcome
        let archivePath: String?
        let sha256: String?
        let intentID: UUID?
        let wroteAudit: Bool
    }

    private func archiveSingleFile(filePath: String, fileStat initialStat: Darwin.stat,
                                   tool: String, relativePath: String,
                                   entry: CleanupPlanEntry, runID: UUID,
                                   writeOutcomeToAudit: Bool) async -> SingleFileResult {
        // (a) Verify file kind, owner, non-dataless, and parent chain.
        guard (initialStat.st_mode & S_IFMT) == S_IFREG else {
            return SingleFileResult(outcome: .skipped([.isSymlink]), archivePath: nil, sha256: nil, intentID: nil, wroteAudit: false)
        }
        guard (initialStat.st_flags & Self.datalessFlag) == 0 else {
            return SingleFileResult(outcome: .skipped([.datalessFile]), archivePath: nil, sha256: nil, intentID: nil, wroteAudit: false)
        }
        guard initialStat.st_uid == userID else {
            return SingleFileResult(outcome: .skipped([.notOwnedByUser(uid: UInt32(initialStat.st_uid))]),
                                    archivePath: nil, sha256: nil, intentID: nil, wroteAudit: false)
        }
        if let parentErr = verifyParentChain(of: filePath) {
            return SingleFileResult(outcome: .skipped([parentErr]), archivePath: nil, sha256: nil, intentID: nil, wroteAudit: false)
        }

        let fileSize = Int64(initialStat.st_size)
        let allocatedBytes = Int64(initialStat.st_blocks) * 512

        // (b) Free-space precondition: free >= estimated compressed size + 1 GB.
        let estimated = estimatedArchiveBytes(for: filePath, fallbackSize: max(fileSize, allocatedBytes))
        let probePath = existingArchiveProbePath()
        let availableBytes: Int64
        do {
            let info = try await volumeInfo.info(forPath: probePath)
            availableBytes = info.availableBytes
        } catch {
            return SingleFileResult(outcome: .failed("Could not read volume free space: \(error)"),
                                    archivePath: nil, sha256: nil, intentID: nil, wroteAudit: false)
        }
        guard availableBytes >= estimated + Self.freeSpaceHeadroomBytes else {
            return SingleFileResult(outcome: .skipped([.insufficientSpaceForArchive]),
                                    archivePath: nil, sha256: nil, intentID: nil, wroteAudit: false)
        }

        // Prepare archive directory & unique destination `.gz` path.
        let finalURL: URL
        let partialURL: URL
        do {
            let target = try prepareArchiveDestination(tool: tool, relativePath: relativePath)
            finalURL = target.finalURL
            partialURL = target.partialURL
        } catch {
            return SingleFileResult(outcome: .failed("Could not prepare archive folder: \(error)"),
                                    archivePath: nil, sha256: nil, intentID: nil, wroteAudit: false)
        }

        // (c) + (d) Stream-compress to `.partial` while hashing original, run optional hook, verify round-trip, re-lstat.
        let stepCD: Result<(Gzip.CompressResult, Gzip.DecompressResult), ArchiveStepFailure> = Self.withNoDatalessMaterialize {
            do {
                let comp = try compressToPartial(sourcePath: filePath, expectedStat: initialStat, partialURL: partialURL)
                try afterPartialWrite?(partialURL)
                let decomp = try verifyPartial(partialURL: partialURL, expectedOriginal: comp)
                guard verifyUnchanged(path: filePath, expected: initialStat) else {
                    throw ArchiveStepFailure.blocker(.identityChanged)
                }
                return .success((comp, decomp))
            } catch let failure as ArchiveStepFailure {
                _ = Darwin.unlink(partialURL.path)
                return .failure(failure)
            } catch {
                _ = Darwin.unlink(partialURL.path)
                return .failure(.failed("\(error)"))
            }
        }

        let compResult: Gzip.CompressResult
        switch stepCD {
        case .success(let pair):
            compResult = pair.0
        case .failure(let failure):
            switch failure {
            case .blocker(let b):
                return SingleFileResult(outcome: .skipped([b]), archivePath: nil, sha256: nil, intentID: nil, wroteAudit: false)
            case .failed(let msg):
                return SingleFileResult(outcome: .failed(msg), archivePath: nil, sha256: nil, intentID: nil, wroteAudit: false)
            }
        }

        // (e) Rename `.partial` → `.gz` (RENAME_EXCL), copy original mtime, mode 0600, append manifest + fsync.
        do {
            try finalizeArchiveFile(partialURL: partialURL, finalURL: finalURL, originalMtime: initialStat.st_mtimespec)
        } catch {
            _ = Darwin.unlink(partialURL.path)
            return SingleFileResult(outcome: .failed("Failed to finalize archive: \(error)"),
                                    archivePath: nil, sha256: nil, intentID: nil, wroteAudit: false)
        }

        let mtimeDate = Self.date(from: initialStat.st_mtimespec)
        let manifestEntry = LogArchiveManifestEntry(
            originalPath: filePath,
            archivePath: finalURL.path,
            size: compResult.originalBytes,
            mtime: mtimeDate,
            sha256Original: compResult.originalSHA256,
            sha256Archive: compResult.compressedSHA256,
            archivedAt: now(),
            runID: runID
        )
        do {
            try await manifest.append(manifestEntry)
        } catch {
            return SingleFileResult(outcome: .failed("Failed to write archive manifest: \(error)"),
                                    archivePath: nil, sha256: nil, intentID: nil, wroteAudit: false)
        }

        // (f) Write audit `intent` + `intentID` BEFORE `unlink`.
        let intentID = UUID()
        let intent = AuditRecord(
            timestamp: now(), runID: runID, itemID: entry.item.id, path: filePath, bytes: allocatedBytes,
            action: .compress, result: AuditRecord.intentResult, trashPath: nil, ruleID: entry.item.ruleID,
            tool: entry.item.tool, reasons: [], error: nil, intentID: intentID,
            archivePath: finalURL.path, sha256: compResult.originalSHA256
        )
        do {
            try await auditLog.appendStandalone(intent)
        } catch {
            return SingleFileResult(outcome: .skipped([.auditIntentNotWritten]),
                                    archivePath: finalURL.path, sha256: compResult.originalSHA256,
                                    intentID: nil, wroteAudit: false)
        }

        // Hook & final fingerprint + parent-fd check right before unlink.
        do {
            try beforeUnlink?(filePath)
            try unlinkVerifiedOriginal(filePath: filePath, expectedStat: initialStat)
        } catch let failure as ArchiveStepFailure {
            let outcome: CleanupOutcome
            let resultStr: String
            let reasons: [String]
            let errStr: String?
            switch failure {
            case .blocker(let b):
                outcome = .skipped([b])
                resultStr = "skipped"
                reasons = [b.auditReason]
                errStr = nil
            case .failed(let msg):
                outcome = .failed(msg)
                resultStr = "failed"
                reasons = []
                errStr = msg
            }
            if writeOutcomeToAudit {
                try? await auditLog.appendStandalone(AuditRecord(
                    timestamp: now(), runID: runID, itemID: entry.item.id, path: filePath, bytes: allocatedBytes,
                    action: .compress, result: resultStr, trashPath: nil, ruleID: entry.item.ruleID,
                    tool: entry.item.tool, reasons: reasons, error: errStr, intentID: intentID,
                    archivePath: finalURL.path, sha256: compResult.originalSHA256
                ))
            }
            return SingleFileResult(outcome: outcome, archivePath: finalURL.path,
                                    sha256: compResult.originalSHA256, intentID: intentID,
                                    wroteAudit: writeOutcomeToAudit)
        } catch {
            let msg = "\(error)"
            if writeOutcomeToAudit {
                try? await auditLog.appendStandalone(AuditRecord(
                    timestamp: now(), runID: runID, itemID: entry.item.id, path: filePath, bytes: allocatedBytes,
                    action: .compress, result: "failed", trashPath: nil, ruleID: entry.item.ruleID,
                    tool: entry.item.tool, reasons: [], error: msg, intentID: intentID,
                    archivePath: finalURL.path, sha256: compResult.originalSHA256
                ))
            }
            return SingleFileResult(outcome: .failed(msg), archivePath: finalURL.path,
                                    sha256: compResult.originalSHA256, intentID: intentID,
                                    wroteAudit: writeOutcomeToAudit)
        }

        if writeOutcomeToAudit {
            try? await auditLog.appendStandalone(AuditRecord(
                timestamp: now(), runID: runID, itemID: entry.item.id, path: filePath, bytes: allocatedBytes,
                action: .compress, result: "archived", trashPath: nil, ruleID: entry.item.ruleID,
                tool: entry.item.tool, reasons: [], error: nil, intentID: intentID,
                archivePath: finalURL.path, sha256: compResult.originalSHA256
            ))
        }
        return SingleFileResult(outcome: .archived(archivePath: finalURL.path),
                                archivePath: finalURL.path, sha256: compResult.originalSHA256,
                                intentID: intentID, wroteAudit: writeOutcomeToAudit)
    }

    // MARK: Restore

    /// Restores an archived `.gz` file without ever overwriting an existing destination.
    /// Removes the `.gz`, marks the manifest entry restored, and writes a standalone `"restored"` audit record.
    public func restore(archivePath: String,
                        originalPath: String? = nil,
                        conflictPolicy: RestoreConflictPolicy = .refuse) async throws -> RestoreResult {
        let cleanArchive = PathNormalization.lexical(archivePath)
        let archiveRoot = PathCanonicalizer.key(Self.archiveRootURL(environment: environment).path)
        let archiveKey = PathCanonicalizer.key(cleanArchive)
        guard archiveKey.components.count > archiveRoot.components.count,
              Array(archiveKey.components.prefix(archiveRoot.components.count)) == archiveRoot.components else {
            throw RestoreError.invalidArchivePath(cleanArchive)
        }

        let sr = statFile(cleanArchive)
        guard sr.errno == 0 else { throw RestoreError.archiveNotFound(cleanArchive) }
        if (sr.stat.st_mode & S_IFMT) == S_IFLNK { throw RestoreError.archiveIsSymlink(cleanArchive) }
        guard (sr.stat.st_mode & S_IFMT) == S_IFREG else { throw RestoreError.invalidArchivePath(cleanArchive) }

        let manifestEntry = try await manifest.entry(forArchivePath: cleanArchive)
        let targetOriginal = originalPath ?? manifestEntry?.originalPath
        guard let rawDest = targetOriginal else {
            throw RestoreError.manifestMissing(cleanArchive)
        }
        guard let expectedSHA = manifestEntry?.sha256Original else {
            throw RestoreError.manifestMissing(cleanArchive)
        }

        let destPath = try resolveRestoreDestination(rawDest, conflictPolicy: conflictPolicy)
        let parentDir = URL(fileURLWithPath: destPath).deletingLastPathComponent()
        // Check the part that already exists BEFORE creating anything: a symlinked ancestor must not steer mkdir.
        if verifyExistingAncestors(of: parentDir.path) != nil {
            throw RestoreError.unsafeDestination(destPath)
        }
        try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        if verifyParentChain(of: destPath) != nil {
            throw RestoreError.unsafeDestination(destPath)
        }

        let partialPath = parentDir.appendingPathComponent(".\(UUID().uuidString).restore.partial").path
        let decompResult: Gzip.DecompressResult
        do {
            decompResult = try Self.withNoDatalessMaterialize {
                let srcFD = Darwin.open(cleanArchive, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
                guard srcFD >= 0 else { throw RestoreError.io("open archive errno \(Darwin.errno)") }
                defer { _ = Darwin.close(srcFD) }

                let dstFD = Darwin.open(partialPath, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
                guard dstFD >= 0 else { throw RestoreError.io("create restore partial errno \(Darwin.errno)") }
                var renamed = false
                defer {
                    _ = Darwin.close(dstFD)
                    if !renamed { _ = Darwin.unlink(partialPath) }
                }

                let res = try Gzip.decompressStream(from: srcFD, to: dstFD)
                guard res.decompressedSHA256 == expectedSHA else {
                    throw RestoreError.verificationFailed("SHA-256 mismatch (expected \(expectedSHA), got \(res.decompressedSHA256))")
                }
                if let mtime = manifestEntry?.mtime {
                    Self.setModificationTime(fd: dstFD, date: mtime)
                }
                guard fsync(dstFD) == 0 else { throw RestoreError.io("fsync errno \(Darwin.errno)") }
                // RENAME_EXCL guarantees we never overwrite even if a file appeared concurrently.
                guard renamex_np(partialPath, destPath, UInt32(RENAME_EXCL)) == 0 else {
                    if Darwin.errno == EEXIST { throw RestoreError.destinationExists(destPath) }
                    throw RestoreError.io("rename errno \(Darwin.errno)")
                }
                renamed = true
                return res
            }
        } catch let e as RestoreError {
            throw e
        } catch {
            throw RestoreError.verificationFailed("\(error)")
        }

        _ = Darwin.unlink(cleanArchive)
        let restoredAt = now()
        try await manifest.markRestored(archivePath: cleanArchive, restoredPath: destPath, at: restoredAt)

        let inferredTool = ToolID(rawValue: Self.toolFromArchivePath(cleanArchive, root: Self.archiveRootURL(environment: environment).path) ?? ToolID.claudeCode.rawValue)
        let audit = AuditRecord(
            timestamp: restoredAt,
            runID: UUID(),
            itemID: "restore|\(destPath)",
            path: destPath,
            bytes: decompResult.decompressedBytes,
            action: .compress,
            result: "restored",
            trashPath: nil,
            ruleID: "logzip.restore",
            tool: inferredTool,
            reasons: [],
            error: nil,
            archivePath: cleanArchive,
            sha256: decompResult.decompressedSHA256
        )
        try await auditLog.appendStandalone(audit)

        return RestoreResult(restoredPath: destPath, archivePath: cleanArchive,
                             bytes: decompResult.decompressedBytes, sha256: decompResult.decompressedSHA256)
    }

    // MARK: Internals

    private enum ArchiveStepFailure: Error {
        case blocker(CleanupBlocker)
        case failed(String)
    }

    private func compressToPartial(sourcePath: String, expectedStat: Darwin.stat, partialURL: URL) throws -> Gzip.CompressResult {
        let srcFD = Darwin.open(sourcePath, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard srcFD >= 0 else {
            if Darwin.errno == ENOENT { throw ArchiveStepFailure.blocker(.missing) }
            if Darwin.errno == ELOOP { throw ArchiveStepFailure.blocker(.isSymlink) }
            throw ArchiveStepFailure.failed("open source errno \(Darwin.errno)")
        }
        defer { _ = Darwin.close(srcFD) }

        var fdStat = Darwin.stat()
        guard fstat(srcFD, &fdStat) == 0 else {
            throw ArchiveStepFailure.failed("fstat source errno \(Darwin.errno)")
        }
        guard (fdStat.st_flags & Self.datalessFlag) == 0 else {
            throw ArchiveStepFailure.blocker(.datalessFile)
        }
        guard Self.sameFileFingerprint(fdStat, expectedStat) else {
            throw ArchiveStepFailure.blocker(.identityChanged)
        }

        let dstFD = Darwin.open(partialURL.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard dstFD >= 0 else {
            throw ArchiveStepFailure.failed("open partial errno \(Darwin.errno)")
        }
        defer { _ = Darwin.close(dstFD) }

        let result: Gzip.CompressResult
        do {
            result = try Gzip.compressStream(from: srcFD, to: dstFD)
        } catch {
            throw ArchiveStepFailure.failed("gzip compress failed: \(error)")
        }
        guard fsync(dstFD) == 0 else {
            throw ArchiveStepFailure.failed("fsync partial errno \(Darwin.errno)")
        }
        return result
    }

    private func verifyPartial(partialURL: URL, expectedOriginal: Gzip.CompressResult) throws -> Gzip.DecompressResult {
        let fd = Darwin.open(partialURL.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw ArchiveStepFailure.blocker(.archiveVerifyFailed) }
        defer { _ = Darwin.close(fd) }

        let decomp: Gzip.DecompressResult
        do {
            decomp = try Gzip.decompressStream(from: fd, to: nil)
        } catch {
            throw ArchiveStepFailure.blocker(.archiveVerifyFailed)
        }
        guard decomp.decompressedBytes == expectedOriginal.originalBytes,
              decomp.decompressedSHA256 == expectedOriginal.originalSHA256 else {
            throw ArchiveStepFailure.blocker(.archiveVerifyFailed)
        }
        return decomp
    }

    private func finalizeArchiveFile(partialURL: URL, finalURL: URL, originalMtime: timespec) throws {
        guard renamex_np(partialURL.path, finalURL.path, UInt32(RENAME_EXCL)) == 0 else {
            throw ArchiveStepFailure.failed("renamex_np errno \(Darwin.errno)")
        }
        let fd = Darwin.open(finalURL.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        if fd >= 0 {
            defer { _ = Darwin.close(fd) }
            _ = fchmod(fd, 0o600)
            var times = [timespec(tv_sec: originalMtime.tv_sec, tv_nsec: originalMtime.tv_nsec),
                         timespec(tv_sec: originalMtime.tv_sec, tv_nsec: originalMtime.tv_nsec)]
            _ = futimens(fd, &times)
        }
    }

    private func unlinkVerifiedOriginal(filePath: String, expectedStat: Darwin.stat) throws {
        let url = URL(fileURLWithPath: filePath)
        let parentPath = url.deletingLastPathComponent().path
        let fileName = url.lastPathComponent

        if let parentErr = verifyParentChain(of: filePath) {
            throw ArchiveStepFailure.blocker(parentErr)
        }
        let parentFD = Darwin.open(parentPath, O_RDONLY | O_NOFOLLOW | O_DIRECTORY | O_CLOEXEC)
        guard parentFD >= 0 else {
            throw ArchiveStepFailure.failed("open parent errno \(Darwin.errno)")
        }
        defer { _ = Darwin.close(parentFD) }

        var st = Darwin.stat()
        guard fstatat(parentFD, fileName, &st, AT_SYMLINK_NOFOLLOW) == 0 else {
            if Darwin.errno == ENOENT { throw ArchiveStepFailure.blocker(.missing) }
            throw ArchiveStepFailure.failed("fstatat errno \(Darwin.errno)")
        }
        guard (st.st_mode & S_IFMT) == S_IFREG else { throw ArchiveStepFailure.blocker(.isSymlink) }
        guard (st.st_flags & Self.datalessFlag) == 0 else { throw ArchiveStepFailure.blocker(.datalessFile) }
        guard Self.sameFileFingerprint(st, expectedStat) else { throw ArchiveStepFailure.blocker(.identityChanged) }
        // Also compare with injected statFile (allows tests to simulate change between hash and unlink).
        let hookStat = statFile(filePath)
        guard hookStat.errno == 0, Self.sameFileFingerprint(hookStat.stat, expectedStat) else {
            throw ArchiveStepFailure.blocker(.identityChanged)
        }

        guard unlinkat(parentFD, fileName, 0) == 0 else {
            throw ArchiveStepFailure.failed("unlinkat errno \(Darwin.errno)")
        }
    }

    private func verifyUnchanged(path: String, expected: Darwin.stat) -> Bool {
        guard verifyParentChain(of: path) == nil else { return false }
        let sr = statFile(path)
        guard sr.errno == 0, (sr.stat.st_mode & S_IFMT) == S_IFREG else { return false }
        return Self.sameFileFingerprint(sr.stat, expected)
    }

    /// Same check as `verifyParentChain`, applied to the deepest ancestor of `dir` that exists (the rest is still to be created).
    func verifyExistingAncestors(of dir: String) -> CleanupBlocker? {
        var probe = (dir as NSString).standardizingPath
        var st = Darwin.stat()
        while probe != "/" && lstat(probe, &st) != 0 {
            guard errno == ENOENT else { return .symlinkInParentChain(resolvedParent: "(unresolvable)") }
            probe = (probe as NSString).deletingLastPathComponent
        }
        return verifyParentChain(of: probe + "/x")
    }

    private func verifyParentChain(of path: String) -> CleanupBlocker? {
        let parent = (path as NSString).deletingLastPathComponent
        guard let resolved = realpath(parent, nil) else {
            return .symlinkInParentChain(resolvedParent: "(unresolvable)")
        }
        defer { free(resolved) }
        let resolvedPath = String(cString: resolved)
        if PathCanonicalizer.key(resolvedPath) != PathCanonicalizer.key(parent) {
            return .symlinkInParentChain(resolvedParent: resolvedPath)
        }
        return nil
    }

    private func prepareArchiveDestination(tool: String, relativePath: String) throws -> (finalURL: URL, partialURL: URL) {
        let root = Self.archiveRootURL(environment: environment)
        let base = root.appendingPathComponent(tool, isDirectory: true)
        let desired = base.appendingPathComponent(relativePath + ".gz", isDirectory: false)
        let parentDir = desired.deletingLastPathComponent()

        try ensureArchiveDirHierarchy(root: root, targetDir: parentDir)

        var candidate = desired
        var probe = Darwin.stat()
        if lstat(candidate.path, &probe) == 0 {
            let dir = desired.deletingLastPathComponent()
            let name = desired.deletingPathExtension().lastPathComponent
            candidate = dir.appendingPathComponent("\(name)-\(UUID().uuidString.prefix(8)).gz", isDirectory: false)
        }
        let partial = candidate.deletingLastPathComponent()
            .appendingPathComponent(".\(candidate.lastPathComponent).\(UUID().uuidString).partial", isDirectory: false)
        return (candidate, partial)
    }

    private func ensureArchiveDirHierarchy(root: URL, targetDir: URL) throws {
        try LogArchiveManifest.ensureSecureDirectory(root, userID: userID)
        let rootComps = PathNormalization.components(root.path).map(String.init)
        let targetComps = PathNormalization.components(targetDir.path).map(String.init)
        guard targetComps.count >= rootComps.count,
              Array(targetComps.prefix(rootComps.count)) == rootComps else {
            throw AuditLogError.unsafePath(targetDir.path)
        }
        var current = root
        for comp in targetComps.dropFirst(rootComps.count) {
            current = current.appendingPathComponent(comp, isDirectory: true)
            try LogArchiveManifest.ensureSecureDirectory(current, userID: userID)
        }
    }

    private func existingArchiveProbePath() -> String {
        let fm = FileManager.default
        let candidates = [
            Self.archiveRootURL(environment: environment).path,
            environment.applicationSupport + "/AIDiskKeeper",
            environment.applicationSupport,
            environment.home,
        ]
        for c in candidates where fm.fileExists(atPath: c) { return c }
        return environment.home
    }

    private func resolveRestoreDestination(_ rawDest: String, conflictPolicy: RestoreConflictPolicy) throws -> String {
        let clean = PathNormalization.lexical(rawDest)
        if let pathGuard, !pathGuard.check(clean).isAllowed {
            throw RestoreError.unsafeDestination(clean)
        }
        var st = Darwin.stat()
        if lstat(clean, &st) != 0 {
            if Darwin.errno == ENOENT { return clean }
            throw RestoreError.io("lstat dest errno \(Darwin.errno)")
        }
        switch conflictPolicy {
        case .refuse:
            throw RestoreError.destinationExists(clean)
        case .writeRestoredSibling:
            let url = URL(fileURLWithPath: clean)
            let dir = url.deletingLastPathComponent()
            let ext = url.pathExtension
            let stem = url.deletingPathExtension().lastPathComponent
            let altName = ext.isEmpty ? "\(stem).restored" : "\(stem).restored.\(ext)"
            let altPath = dir.appendingPathComponent(altName).path
            if lstat(altPath, &st) == 0 { throw RestoreError.destinationExists(altPath) }
            if Darwin.errno != ENOENT { throw RestoreError.io("lstat sibling errno \(Darwin.errno)") }
            return altPath
        }
    }

    private struct CollectedDir {
        var files: [(path: String, relativePath: String, stat: Darwin.stat)] = []
        var datalessPaths: [String] = []
        var subdirs: [String] = []
        var blockingError: CleanupBlocker?
    }

    private func collectDirectoryFiles(rootPath: String, baseRelative: String) -> CollectedDir {
        var out = CollectedDir()
        func walk(dirPath: String, relPrefix: String) {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: dirPath) else {
                out.blockingError = .sizingFailed("Could not list directory \(dirPath)")
                return
            }
            for name in names.sorted() {
                let full = dirPath + "/" + name
                let rel = relPrefix + "/" + name
                let sr = statFile(full)
                guard sr.errno == 0 else {
                    out.blockingError = .sizingFailed("lstat \(full) errno \(sr.errno)")
                    return
                }
                if (sr.stat.st_flags & Self.datalessFlag) != 0 {
                    out.datalessPaths.append(full)
                    continue
                }
                switch sr.stat.st_mode & S_IFMT {
                case S_IFLNK:
                    out.blockingError = .isSymlink
                    return
                case S_IFDIR:
                    out.subdirs.append(full)
                    walk(dirPath: full, relPrefix: rel)
                    if out.blockingError != nil { return }
                case S_IFREG:
                    out.files.append((full, rel, sr.stat))
                default:
                    break
                }
            }
        }
        walk(dirPath: rootPath, relPrefix: baseRelative)
        return out
    }

    private func firstRegularSampleFile(at path: String) -> String? {
        let sr = statFile(path)
        guard sr.errno == 0, (sr.stat.st_flags & Self.datalessFlag) == 0 else { return nil }
        switch sr.stat.st_mode & S_IFMT {
        case S_IFREG:
            return path
        case S_IFDIR:
            guard let kids = try? FileManager.default.contentsOfDirectory(atPath: path) else { return nil }
            for k in kids.sorted() {
                let child = path + "/" + k
                if let found = firstRegularSampleFile(at: child) { return found }
            }
            return nil
        default:
            return nil
        }
    }

    private func sampleCompressionRatio(at filePath: String) -> Double? {
        let sr = statFile(filePath)
        guard sr.errno == 0, (sr.stat.st_mode & S_IFMT) == S_IFREG, (sr.stat.st_flags & Self.datalessFlag) == 0 else {
            return nil
        }
        let fd = Darwin.open(filePath, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { _ = Darwin.close(fd) }

        var buf = [UInt8](repeating: 0, count: Self.sampleSizeBytes)
        var got = 0
        while got < Self.sampleSizeBytes {
            let n = buf.withUnsafeMutableBufferPointer { ptr in
                Darwin.read(fd, ptr.baseAddress! + got, ptr.count - got)
            }
            if n < 0 {
                if Darwin.errno == EINTR { continue }
                return nil
            }
            if n == 0 { break }
            got += n
        }
        guard got > 0 else { return 0.3 }
        guard let compressed = try? Gzip.compress(Data(buf.prefix(got))) else { return nil }
        let ratio = Double(compressed.count) / Double(got)
        return min(max(ratio, 0.01), 1.1)
    }

    private static func sameFileFingerprint(_ a: Darwin.stat, _ b: Darwin.stat) -> Bool {
        a.st_dev == b.st_dev
            && a.st_ino == b.st_ino
            && a.st_size == b.st_size
            && a.st_mtimespec.tv_sec == b.st_mtimespec.tv_sec
            && a.st_mtimespec.tv_nsec == b.st_mtimespec.tv_nsec
    }

    private static func date(from ts: timespec) -> Date {
        Date(timeIntervalSince1970: Double(ts.tv_sec) + Double(ts.tv_nsec) / 1e9)
    }

    private static func setModificationTime(fd: Int32, date: Date) {
        let interval = date.timeIntervalSince1970
        let sec = Int(floor(interval))
        let nsec = min(max(0, Int((interval - Double(sec)) * 1_000_000_000)), 999_999_999)
        var times = [timespec(tv_sec: sec, tv_nsec: nsec), timespec(tv_sec: sec, tv_nsec: nsec)]
        _ = futimens(fd, &times)
    }

    private static func toolFromArchivePath(_ archivePath: String, root: String) -> String? {
        let rootComps = PathNormalization.components(root)
        let archComps = PathNormalization.components(archivePath)
        guard archComps.count > rootComps.count else { return nil }
        return String(archComps[rootComps.count])
    }

    private static func withNoDatalessMaterialize<T>(_ body: () throws -> T) rethrows -> T {
        let oldPolicy = getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD)
        _ = setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD,
                           IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
        defer {
            if oldPolicy != -1 {
                _ = setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, oldPolicy)
            }
        }
        return try body()
    }
}
