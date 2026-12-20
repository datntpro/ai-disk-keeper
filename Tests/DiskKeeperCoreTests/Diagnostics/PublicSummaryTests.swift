import XCTest
@testable import DiskKeeperCore

final class PublicSummaryTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_797_577_331)   // 2026-12-18

    private func report(message: String?, frames: [String] = ["DiskKeeperCore  ScanEngine.measure(_:) + 212",
                                                              "DiskKeeperCore  SizeCache.lookup(_:) + 88",
                                                              "AIDiskKeeperUI  ScanModel.run() + 1040"]) -> DiagnosticReport {
        DiagnosticReport(kind: .crash, date: date, appVersion: "1.1.0 (42)", osVersion: "macOS 15.2 (24C101)",
                         summary: DiagnosticSummary(reason: "EXC_BAD_ACCESS (SIGSEGV)", message: message, topFrames: frames, deviceType: "Mac15,3"),
                         payload: .object(["callStackTree": .string("RAW-ONLY-MARKER")]))
    }

    func test_A10_text_is_the_summary_only_with_title_and_no_raw_json() {
        let s = PublicSummary(report: report(message: "open failed: ~/Projects/khach-hang-x/node_modules"))
        XCTAssertEqual(s.title, "Crash: EXC_BAD_ACCESS in ScanEngine.measure (1.1.0)")
        XCTAssertEqual(s.body, """
            App: AI Disk Keeper 1.1.0 (42)
            macOS: 15.2 (24C101) · Mac15,3
            Kind: Crash · 2026-12-18
            Reason: EXC_BAD_ACCESS (SIGSEGV)
            Message: open failed: [path removed]
            Top frames:
              DiskKeeperCore  ScanEngine.measure(_:) + 212
              DiskKeeperCore  SizeCache.lookup(_:) + 88
              AIDiskKeeperUI  ScanModel.run() + 1040
            """)
        XCTAssertFalse(s.body.contains("RAW-ONLY-MARKER"))
        XCTAssertFalse(s.body.contains("{"))
    }

    func test_A10_the_url_carries_exactly_the_previewed_title_and_body() throws {
        let s = PublicSummary(report: report(message: "x"))
        let url = s.issueURL()
        let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(url.host, "github.com")
        XCTAssertEqual(url.path, "/datntpro/ai-disk-keeper/issues/new")
        XCTAssertEqual(items.first { $0.name == "title" }?.value, s.title)
        XCTAssertEqual(items.first { $0.name == "body" }?.value, s.body)
        XCTAssertEqual(s.sentBody(), s.body)
    }

    func test_B10_no_file_path_survives_in_title_or_body() {
        let messages = [
            "open failed: ~/Projects/khach-hang-x/file.txt",
            "cannot read /Users/bob/Documents/secret plan/a.txt now",
            "no such file Projects/client-x/file",
            "bad url file:///Volumes/Backup%20Drive/x",
            "write to /Volumes/My Backup Disk/Photos failed",
            "failed ~/",
            "tilde ~/Projects/…/node_modules and more words after",
            "windows C:\\Users\\bob\\x",
        ]
        for m in messages {
            let s = PublicSummary(report: report(message: m))
            for text in [s.title, s.body, s.sentBody()] {
                for leak in ["khach-hang", "bob", "secret", "client-x", "Backup", "Photos", "Projects", "node_modules", "~/", "/Users", "file:", "/Volumes"] {
                    XCTAssertFalse(text.contains(leak), "\(leak) leaked from \"\(m)\": \(text)")
                }
                XCTAssertFalse(text.contains("\\"))
            }
            XCTAssertTrue(s.body.contains("[path removed]"), m)
        }
    }

    func test_B10_quoted_file_and_folder_names_and_percent_encoded_paths_are_removed() {
        let messages = [
            "The file “Hop dong khach hang X.pdf” couldn’t be opened.",
            "“khach-hang-x” couldn’t be moved to the Trash.",
            "%2FUsers%2Fbob%2Fkhach-hang-x",
            "see %252FUsers%252Fbob%252Fkhach-hang-x",
            "The folder \"khach hang x\" doesn't exist; also 'Du an bi mat' failed.",
            "Cannot open «Hop dong X» or „Hop dong Y“.",
        ]
        for m in messages {
            let s = PublicSummary(report: report(message: m))
            for text in [s.title, s.body, s.sentBody()] {
                for leak in ["Hop dong", "khach", "bob", "Du an", "bi mat", "Users", "%2F", "%2f"] {
                    XCTAssertFalse(text.contains(leak), "\(leak) leaked from \"\(m)\": \(text)")
                }
            }
        }
        // The rest of the sentence survives.
        let s = PublicSummary(report: report(message: "The file “Hop dong khach hang X.pdf” couldn’t be opened."))
        XCTAssertTrue(s.body.contains("Message: The file [path removed] couldn’t be opened."), s.body)
    }

    func test_B10_apostrophes_in_ordinary_words_do_not_eat_the_message() {
        let s = PublicSummary(report: report(message: "can't read it and don't retry"))
        XCTAssertTrue(s.body.contains("Message: can't read it and don't retry"), s.body)
    }

    func test_B11_a_very_long_title_is_cut_and_the_whole_url_stays_under_8_KB() {
        var r = report(message: "x")
        r.summary.topFrames = ["Bin  " + String(repeating: "Sym", count: 1000) + " + 4"]
        let s = PublicSummary(report: r)
        XCTAssertLessThanOrEqual(s.title.count, PublicSummary.maxTitleLength)
        XCTAssertLessThanOrEqual(s.issueURL().absoluteString.utf8.count, PublicSummary.maxURLLength)
        var multibyte = r
        multibyte.summary.topFrames = ["Bin  " + String(repeating: "việt", count: 1500) + " + 4"]
        XCTAssertLessThanOrEqual(PublicSummary(report: multibyte).issueURL().absoluteString.utf8.count, PublicSummary.maxURLLength)
    }

    func test_B10_the_message_keeps_only_the_text_before_the_first_path() {
        let s = PublicSummary(report: report(message: "open failed: /Users/bob/My Project/file after path"))
        XCTAssertTrue(s.body.contains("Message: open failed: [path removed]\n"))
        XCTAssertFalse(s.body.contains("after path"))
    }

    func test_B10_paths_in_other_fields_are_removed_too() {
        var r = report(message: nil, frames: ["Binary  /Users/bob/Lib.dylib + 4", "Other  Projects/client-x/y"])
        r.summary.reason = "Terminated: /Volumes/Secret/app"
        r.appVersion = "1.1.0 ~/x"
        let s = PublicSummary(report: r)
        for leak in ["bob", "Secret", "client-x", "Projects", "/"] { XCTAssertFalse(s.body.contains(leak), leak) }
    }

    func test_B10_no_slash_at_all_in_a_normal_body() {
        XCTAssertFalse(PublicSummary(report: report(message: "plain message")).body.contains("/"))
    }

    func test_B11_the_url_is_percent_encoded_for_vietnamese_ampersand_hash_and_newlines() throws {
        let s = PublicSummary(report: report(message: "Tiếng Việt & #1 dòng"))
        let url = s.issueURL()
        let q = try XCTUnwrap(url.query)
        XCTAssertFalse(q.contains(" ") || q.contains("#") || q.contains("\n"))
        XCTAssertEqual(q.filter { $0 == "&" }.count, 1)   // only the separator between title and body
        XCTAssertTrue(q.contains("Ti%E1%BA%BFng"))
        let body = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "body" }?.value)
        XCTAssertTrue(body.contains("Tiếng Việt & #1 dòng"))
        XCTAssertTrue(body.contains("\n"))
    }

    func test_B11_a_long_body_is_cut_with_a_notice_and_the_url_stays_under_the_limit() throws {
        let huge = String(repeating: "word ", count: 20_000)
        let s = PublicSummary(report: report(message: huge))
        let url = s.issueURL(truncatedMarker: "…(truncated)")
        XCTAssertLessThanOrEqual(url.absoluteString.utf8.count, PublicSummary.maxURLLength)
        XCTAssertLessThan(PublicSummary.maxURLLength, 8192)
        let body = s.sentBody(truncatedMarker: "…(truncated)")
        XCTAssertTrue(body.hasSuffix("…(truncated)"))
        XCTAssertFalse(body.contains("Top frames"))   // cut off
    }

    func test_B11_multibyte_text_is_cut_within_the_limit() {
        let s = PublicSummary(report: report(message: String(repeating: "việt ", count: 5_000)))
        XCTAssertLessThanOrEqual(s.issueURL().absoluteString.utf8.count, PublicSummary.maxURLLength)
    }

    func test_hang_title_and_duration() {
        var r = report(message: nil)
        r.kind = .hang
        r.summary.reason = nil
        r.summary.hangSeconds = 2.4
        let s = PublicSummary(report: r)
        XCTAssertEqual(s.title, "Hang: 2.4 s in ScanEngine.measure (1.1.0)")
        XCTAssertTrue(s.body.contains("Kind: Hang · 2.4 s · 2026-12-18"))
    }
}
