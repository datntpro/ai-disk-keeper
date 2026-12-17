import XCTest
@testable import DiskKeeperCore

final class TrashInfoTests: XCTestCase {
    func testMeasuredMatchesFileSizer() async throws {
        let fx = try FixtureHome()
        _ = try fx.file(".Trash/a", bytes: 5000)
        _ = try fx.file(".Trash/b", bytes: 5000)
        _ = try fx.file(".Trash/sub/c", bytes: 5000)
        let info = try await TrashSizer(environment: fx.env).measure()
        let expected = try FileSizer().sizeBlocking(of: URL(fileURLWithPath: fx.home + "/.Trash")).allocatedBytes
        XCTAssertEqual(info.state, .measured)
        XCTAssertEqual(info.allocatedBytes, expected)
        XCTAssertEqual(info.itemCount, 3)
        XCTAssertEqual(info.path, fx.home + "/.Trash")
    }

    func testMissingTrashIsZero() async throws {
        let fx = try FixtureHome()
        let info = try await TrashSizer(environment: fx.env).measure()
        XCTAssertEqual(info, TrashInfo(path: fx.home + "/.Trash", state: .measured, allocatedBytes: 0, itemCount: 0))
    }

    func testErrorMapping() {
        XCTAssertEqual(TrashInfo.State.from(error: FileSizerError.rootInaccessible(path: "/x", errno: EPERM)), .needsFullDiskAccess)
        XCTAssertEqual(TrashInfo.State.from(error: FileSizerError.rootInaccessible(path: "/x", errno: EACCES)), .unavailable(errno: EACCES))
        XCTAssertEqual(TrashInfo.State.from(error: CocoaError(.fileReadUnknown)), .unavailable(errno: nil))
    }

    func testInjectedSizerErrorsBecomeStates() async throws {
        let fx = try FixtureHome()
        let fda = TrashSizer(environment: fx.env) { _ in throw FileSizerError.rootInaccessible(path: "x", errno: EPERM) }
        let r = try await fda.measure()
        XCTAssertEqual(r.state, .needsFullDiskAccess)
        XCTAssertNil(r.allocatedBytes)
    }

    func testCancellationPropagates() async throws {
        let fx = try FixtureHome()
        let s = TrashSizer(environment: fx.env) { _ in throw CancellationError() }
        do { _ = try await s.measure(); XCTFail() } catch is CancellationError {}
    }
}

final class ExternalTrashSizerTests: XCTestCase {
    private func makeRoot() throws -> TemporaryDirectory { try TemporaryDirectory() }

    func testMeasuresPerVolumeTrashForCurrentUser() async throws {
        let fx = try FixtureHome()
        let tmp = try makeRoot()
        _ = try tmp.file("Vols/Disk A/.Trashes/501/x", contents: Data(repeating: 1, count: 4096))
        _ = try tmp.file("Vols/Disk A/.Trashes/502/other", contents: Data(repeating: 1, count: 4096))
        _ = try tmp.file("Vols/Disk B/data", contents: Data(count: 1))
        let root = tmp.path("Vols")
        let sizer = ExternalTrashSizer(environment: fx.env, volumesRoot: root, uid: 501) { _ in
            SizeReport(allocatedBytes: 4096)
        }
        let r = try await sizer.measure()
        XCTAssertEqual(r.count, 1)
        XCTAssertEqual(r[0].volumeName, "Disk A")
        XCTAssertEqual(r[0].path, root + "/Disk A/.Trashes/501")
        XCTAssertEqual(r[0].allocatedBytes, 4096)
        XCTAssertEqual(r[0].itemCount, 1)
    }

    func testStartupVolumeSymlinkAndHiddenEntriesSkipped() async throws {
        let fx = try FixtureHome()
        let tmp = try makeRoot()
        _ = try tmp.file("Vols/.hidden/.Trashes/501/x", contents: Data(count: 1))
        try FileManager.default.createDirectory(atPath: tmp.path("Vols"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: tmp.path("Vols/Macintosh HD"), withDestinationPath: "/")
        let sizer = ExternalTrashSizer(environment: fx.env, volumesRoot: tmp.path("Vols"), uid: 501) { _ in
            XCTFail("must not measure"); throw CancellationError()
        }
        let r = try await sizer.measure()
        XCTAssertTrue(r.isEmpty)
    }

    func testPermissionDeniedBecomesFullDiskAccessState() async throws {
        let fx = try FixtureHome()
        let tmp = try makeRoot()
        _ = try tmp.file("Vols/Disk A/.Trashes/501/x", contents: Data(count: 1))
        let sizer = ExternalTrashSizer(environment: fx.env, volumesRoot: tmp.path("Vols"), uid: 501) { _ in
            throw FileSizerError.rootInaccessible(path: "x", errno: EPERM)
        }
        let r = try await sizer.measure()
        XCTAssertEqual(r.first?.state, .needsFullDiskAccess)
        XCTAssertNil(r.first?.allocatedBytes)
    }

    func testMissingVolumesRootIsEmpty() async throws {
        let fx = try FixtureHome()
        let r = try await ExternalTrashSizer(environment: fx.env, volumesRoot: fx.home + "/nope", uid: 501).measure()
        XCTAssertTrue(r.isEmpty)
    }

    func testSymlinkedTrashesFoldersAreSkipped() async throws {
        let fx = try FixtureHome()
        let tmp = try makeRoot()
        _ = try tmp.file("Elsewhere/x", contents: Data(count: 1))
        _ = try tmp.file("Vols/Disk A/.Trashes/other/x", contents: Data(count: 1))
        try FileManager.default.createSymbolicLink(atPath: tmp.path("Vols/Disk A/.Trashes/501"), withDestinationPath: tmp.path("Elsewhere"))
        _ = try tmp.file("Vols/Disk B/data", contents: Data(count: 1))
        try FileManager.default.createSymbolicLink(atPath: tmp.path("Vols/Disk B/.Trashes"), withDestinationPath: tmp.path("Vols/Disk A/.Trashes"))
        let sizer = ExternalTrashSizer(environment: fx.env, volumesRoot: tmp.path("Vols"), uid: 501) { _ in
            XCTFail("must not measure a symlinked Trash"); throw CancellationError()
        }
        let r = try await sizer.measure()
        XCTAssertTrue(r.isEmpty)
    }

    func testNonLocalVolumesAreSkipped() async throws {
        let fx = try FixtureHome()
        let tmp = try makeRoot()
        _ = try tmp.file("Vols/Share/.Trashes/501/x", contents: Data(count: 1))
        _ = try tmp.file("Vols/Disk/.Trashes/501/x", contents: Data(count: 1))
        let sizer = ExternalTrashSizer(environment: fx.env, volumesRoot: tmp.path("Vols"), uid: 501,
                                       isLocal: { !$0.hasSuffix("/Share") }) { _ in SizeReport(allocatedBytes: 1) }
        let r = try await sizer.measure()
        XCTAssertEqual(r.map(\.volumeName), ["Disk"])
    }

    func testRealTemporaryVolumeIsLocal() {
        XCTAssertTrue(ExternalTrashSizer.isLocalMount("/"))
        XCTAssertFalse(ExternalTrashSizer.isLocalMount("/definitely/not/mounted"))
    }

    func testSlowVolumeTimesOutWithoutHoldingBackTheOthers() async throws {
        let fx = try FixtureHome()
        let tmp = try makeRoot()
        _ = try tmp.file("Vols/Fast/.Trashes/501/x", contents: Data(count: 1))
        _ = try tmp.file("Vols/Slow/.Trashes/501/x", contents: Data(count: 1))
        let sizer = ExternalTrashSizer(environment: fx.env, volumesRoot: tmp.path("Vols"), uid: 501, timeout: .milliseconds(100)) { url in
            if url.path.contains("/Slow/") { try await Task.sleep(for: .seconds(30)) }
            return SizeReport(allocatedBytes: 4096)
        }
        let started = ContinuousClock.now
        let r = try await sizer.measure()
        XCTAssertLessThan(ContinuousClock.now - started, .seconds(10))
        XCTAssertEqual(r.map(\.volumeName), ["Fast", "Slow"], "rows stay in name order")
        XCTAssertEqual(r[0].state, .measured)
        XCTAssertEqual(r[1].state, .unavailable(errno: ETIMEDOUT))
        XCTAssertNil(r[1].allocatedBytes)
    }

    /// A syscall stuck in the kernel can't be cancelled: the size closure here blocks its thread and never looks at
    /// cancellation, yet `measure()` must return near the timeout, and the fast volume is unaffected.
    func testStuckSyscallDoesNotHoldBackMeasure() async throws {
        let fx = try FixtureHome()
        let tmp = try makeRoot()
        _ = try tmp.file("Vols/Fast/.Trashes/501/x", contents: Data(count: 1))
        _ = try tmp.file("Vols/Stuck/.Trashes/501/x", contents: Data(count: 1))
        let sizer = ExternalTrashSizer(environment: fx.env, volumesRoot: tmp.path("Vols"), uid: 501, timeout: .milliseconds(200)) { url in
            if url.path.contains("/Stuck/") { usleep(4_000_000) }   // uninterruptible, like a hung fts_read
            return SizeReport(allocatedBytes: 4096)
        }
        let started = ContinuousClock.now
        let r = try await sizer.measure()
        XCTAssertLessThan(ContinuousClock.now - started, .seconds(2))
        XCTAssertEqual(r.map(\.volumeName), ["Fast", "Stuck"])
        XCTAssertEqual(r[0].state, .measured)
        XCTAssertEqual(r[1].state, .unavailable(errno: ETIMEDOUT))
    }

    func testRaceIgnoresALateResultAndCancellationResumes() async throws {
        let value = try await ExternalTrashSizer.race(timeout: .milliseconds(50), onTimeout: "timeout") {
            usleep(300_000); return "late"
        }
        XCTAssertEqual(value, "timeout")
        let fast = try await ExternalTrashSizer.race(timeout: .seconds(5), onTimeout: "timeout") { "done" }
        XCTAssertEqual(fast, "done")
        let task = Task { try await ExternalTrashSizer.race(timeout: .seconds(30), onTimeout: "t") { usleep(2_000_000); return "w" } }
        task.cancel()
        do { _ = try await task.value; XCTFail("expected cancellation") } catch is CancellationError {}
    }
}
