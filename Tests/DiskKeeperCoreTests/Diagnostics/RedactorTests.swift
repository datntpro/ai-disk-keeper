import XCTest
@testable import DiskKeeperCore

final class RedactorTests: XCTestCase {
    private let r = Diag.redactor

    func test_B9_home_path_without_trailing_slash() {
        XCTAssertEqual(r.redact("/Users/alice"), "~")
        XCTAssertEqual(r.redact("open /Users/alice failed"), "open ~ failed")
    }

    func test_B9_home_path_any_case() {
        XCTAssertEqual(r.redact("/users/Alice/Library/x"), "~/Library/x")
        XCTAssertEqual(r.redact("/USERS/ALICE/x"), "~/x")
    }

    func test_B9_other_users_home_is_also_removed() {
        XCTAssertEqual(r.redact("/Users/bob/Documents/a.txt"), "~/Documents/a.txt")
    }

    func test_B9_unicode_and_spaces_in_names() {
        let id = Redactor.Identity(userName: "nguyễn.văn", fullName: "Nguyễn Văn An", hostNames: ["Máy của An"], home: "/Users/nguyễn.văn")
        let red = Redactor(id)
        XCTAssertEqual(red.redact("by Nguyễn Văn An on Máy của An"), "by <redacted> on <redacted>")
        XCTAssertEqual(red.redact("/Users/nguyễn.văn/x"), "~/x")
        XCTAssertFalse(red.redact("NGUYỄN VĂN AN").contains("AN"))
    }

    func test_B9_names_with_special_characters() {
        let id = Redactor.Identity(userName: "a.b+c_d", fullName: "O'Brien (Dev)", hostNames: [], home: "/Users/a.b+c_d")
        let red = Redactor(id)
        XCTAssertEqual(red.redact("/Users/a.b+c_d/x O'Brien (Dev)"), "~/x <redacted>")
    }

    func test_B9_host_name_with_local_suffix_in_both_forms() {
        XCTAssertEqual(r.redact("host Alices-MacBook-Pro.local up"), "host <redacted> up")
        XCTAssertEqual(r.redact("host Alices-MacBook-Pro up"), "host <redacted> up")
        XCTAssertEqual(r.redact("Alice's MacBook Pro"), "<redacted>")
    }

    func test_B9_volume_names() {
        XCTAssertEqual(r.redact("/Volumes/Backup Drive/Projects/x"), "/Volumes/<vol>/Projects/x")
        XCTAssertEqual(r.redact("/Volumes/Data"), "/Volumes/<vol>")
        XCTAssertEqual(r.redact("/volumes/Data/x"), "/Volumes/<vol>/x")
    }

    func test_B9_short_names_only_match_whole_words() {
        let id = Redactor.Identity(userName: "al", fullName: "", hostNames: [], home: "/Users/al")
        let red = Redactor(id)
        XCTAssertEqual(red.redact("al signed in; total allocated"), "<redacted> signed in; total allocated")
        XCTAssertEqual(red.redact("/Users/al/x"), "~/x")
    }

    func test_B9_redacts_inside_nested_json_strings_not_numbers() {
        let json: DiagnosticJSON = .object(["a": .array([.string("/Users/alice/x"), .int(5)]), "b": .object(["c": .string("alice")])])
        let out = r.redact(json)
        XCTAssertEqual(out["a"]?.arrayValue?[0], .string("~/x"))
        XCTAssertEqual(out["a"]?.arrayValue?[1], .int(5))
        XCTAssertEqual(out["b"]?["c"], .string("<redacted>"))
    }

    func test_A6_nothing_identifying_is_stored_or_shown() throws {
        let (root, dir) = Diag.tempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ReportStore(directory: dir)
        let crash = Diag.crashJSON(message: "Alice Nguyễn opened /Users/alice/Library on Alices-MacBook-Pro.local (Alice's MacBook Pro)")
        let names = DiagnosticIngest.ingest([Diag.payload(begin: Date(), [(.crash, crash)])], enabledAt: .distantPast,
                                            redactor: Diag.redactor, store: store)
        XCTAssertEqual(names.count, 1)
        let stored = try XCTUnwrap(store.list().first)
        let onDisk = try String(contentsOf: dir.appendingPathComponent(names[0]), encoding: .utf8)
        for text in [onDisk, stored.rawJSON] {
            for secret in ["alice", "Alice", "Nguyễn", "Alices-MacBook", "MacBook Pro", "/Users/"] {
                XCTAssertFalse(text.localizedCaseInsensitiveContains(secret), "\(secret) leaked")
            }
        }
    }
}
