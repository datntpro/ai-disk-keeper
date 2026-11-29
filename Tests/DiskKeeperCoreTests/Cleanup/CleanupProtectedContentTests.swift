import Foundation
import XCTest
@testable import DiskKeeperCore

/// #157 M2: a folder item that CONTAINS protected basenames is blocked when Safe and flagged when Review.
final class CleanupProtectedContentTests: CleanupTestCase {
    /// One entry per protected basename the issue names; `dir` = create it as a folder with a file inside.
    private let cases: [(name: String, dir: Bool)] = [
        (".git", true), (".env", false), ("server.pem", false), ("id_rsa", false), ("id_rsa.pub", false),
        ("login.keychain-db", false), ("Photos.photoslibrary", true),
    ]

    private func make(_ c: (name: String, dir: Bool), under rel: String = "home/cache/x") throws {
        try fx.file("\(rel)/plain.txt", bytes: 100)
        if c.dir { try fx.file("\(rel)/\(c.name)/inner", bytes: 100) } else { try fx.file("\(rel)/\(c.name)", bytes: 100) }
    }

    func testSafeFolderContainingEachProtectedNameIsBlocked() async throws {
        for c in cases {
            try make(c)
            let engine = try makeEngine()
            let plan = await engine.plan([try item("home/cache/x")])
            XCTAssertEqual(plan.entries[0].blockers, [.containsProtectedContent(names: [c.name])], c.name)
            XCTAssertFalse(plan.entries[0].isExecutable, c.name)
            let report = try await engine.execute(plan)
            XCTAssertEqual(skippedCodes(report.results[0].outcome), ["containsProtectedContent"], c.name)
            XCTAssertTrue(exists("home/cache/x/\(c.name)"), c.name)
            XCTAssertTrue(trashContents().isEmpty, c.name)
            try FileManager.default.removeItem(atPath: fx.path("home/cache/x"))
        }
    }

    func testProtectedNameDeepInsideIsFound() async throws {
        try fx.file("home/cache/x/a/b/c/.env", bytes: 10)
        let plan = await (try makeEngine()).plan([try item("home/cache/x")])
        XCTAssertEqual(plan.entries[0].blockers, [.containsProtectedContent(names: [".env"])])
    }

    func testSafeItemTurnedProtectedAfterPlanIsRefusedAtExecute() async throws {
        try fx.file("home/cache/x/plain.txt", bytes: 100)
        let engine = try makeEngine()
        let plan = await engine.plan([try item("home/cache/x")])
        XCTAssertTrue(plan.entries[0].isExecutable)
        try fx.file("home/cache/x/id_ed25519", bytes: 100)
        let report = try await engine.execute(plan)
        guard case .skipped(let b) = report.results[0].outcome else { return XCTFail("\(report.results[0].outcome)") }
        XCTAssertTrue(b.contains(.containsProtectedContent(names: ["id_ed25519"])) || b.contains { if case .changedSinceScan = $0 { return true }; return false }, "\(b)")
        XCTAssertTrue(exists("home/cache/x/id_ed25519"))
    }

    func testReviewFolderIsNotBlockedButReportsTheName() async throws {
        for c in cases {
            try make(c)
            let it = try item("home/cache/x", tier: .review)
            let plan = await (try makeEngine()).plan([it])
            XCTAssertEqual(plan.entries[0].blockers, [], c.name)
            let report = try FileSizer().sizeBlocking(of: it.url)
            XCTAssertEqual(report.protectedContentNames, [c.name], c.name)
            try FileManager.default.removeItem(atPath: fx.path("home/cache/x"))
        }
    }

    func testNarrowNamesAreNotFlagged() throws {
        for name in [".envrc", "id_utils", "environment", "keychain", "pem", "my.git", "gitignore", ".github"] {
            try fx.file("home/cache/y/\(name)", bytes: 10)
        }
        XCTAssertEqual(try FileSizer().sizeBlocking(of: URL(fileURLWithPath: fx.path("home/cache/y"))).protectedContentNames, [])
    }

    func testNamesAreCappedAndDistinct() throws {
        for i in 0..<8 { try fx.file("home/cache/z/d\(i)/.env", bytes: 1) }
        for n in ["a.pem", "b.pem", "c.pem", "d.pem", "e.pem", "f.pem"] { try fx.file("home/cache/z/\(n)", bytes: 1) }
        let names = try FileSizer().sizeBlocking(of: URL(fileURLWithPath: fx.path("home/cache/z"))).protectedContentNames
        XCTAssertEqual(names.count, SizeReport.maxProtectedContentNames)
        XCTAssertEqual(Set(names).count, names.count)
    }

    func testTheRootItselfIsNotListed() throws {
        try fx.file("home/cache/server.pem/inner", bytes: 1)
        XCTAssertEqual(try FileSizer().sizeBlocking(of: URL(fileURLWithPath: fx.path("home/cache/server.pem"))).protectedContentNames, [])
    }

    /// The byte-level matcher the walker uses must agree with the guard's own basename matching.
    func testFastMatcherAgreesWithProtectedPaths() throws {
        let guardian = try makeGuard()
        let names = [".git", ".GIT", ".env", ".ENV", ".env.local", ".envrc", "a.pem", "A.PEM", "pem", ".pem", "id_rsa", "ID_RSA.pub", "id_rsax",
                     "id_utils", "x.keychain-db", "x.keychain", "x.keychain-dbx", "Photos.photoslibrary", "a.PhotosLibrary", "x.fcpbundle",
                     "CLAUDE.md", "claude.MD", "claude.mdx", ".credentials.json", "plain.txt", "é.pem", "ÉNV", "", "id_ed25519", ".git2", "my.git"]
        for n in names where !n.isEmpty {
            let fast = Array(n.utf8).withUnsafeBufferPointer { SensitiveNames.matches($0) }
            XCTAssertEqual(fast, guardian.matchesBasename(n), n)
        }
    }

    func testBuiltInTemplatesFitTheFastMatcherShape() {
        for p in ProtectedPaths.builtInBasenames {
            XCTAssertLessThanOrEqual(p.template.filter { $0 == "*" }.count, 1, p.template)
            XCTAssertFalse(p.template.contains("?") || p.template.contains("["), p.template)
        }
    }

    /// A 000 subfolder cannot be walked, so a `.env` inside it is invisible: a Safe folder must be blocked, not trashed.
    func testSafeFolderWithUnreadableSubfolderIsBlocked() async throws {
        try fx.file("home/cache/x/plain.txt", bytes: 100)
        try fx.file("home/cache/x/locked/.env", bytes: 100)
        let locked = fx.path("home/cache/x/locked")
        let it = try item("home/cache/x")
        XCTAssertEqual(chmod(locked, 0), 0)
        defer { chmod(locked, 0o755) }
        let engine = try makeEngine()
        let plan = await engine.plan([it])
        XCTAssertFalse(plan.entries[0].isExecutable, "\(plan.entries[0].blockers)")
        XCTAssertTrue(plan.entries[0].blockers.contains(.sizingFailed("some files inside could not be read")), "\(plan.entries[0].blockers)")
        let report = try await engine.execute(plan)
        XCTAssertEqual(skippedCodes(report.results[0].outcome), ["sizingFailed"])
        XCTAssertTrue(trashContents().isEmpty)
        chmod(locked, 0o755)
        XCTAssertTrue(exists("home/cache/x/locked/.env"))
    }
}
