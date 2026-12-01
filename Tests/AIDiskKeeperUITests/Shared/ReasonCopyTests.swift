import DiskKeeperCore
import XCTest
@testable import AIDiskKeeperUI

/// Every typed reason Core can return has real copy in both languages (B-L10N-RAW): the text is not empty, is not
/// Core's English `englishText`/a bare key, and differs between English and Vietnamese.
final class ReasonCopyTests: XCTestCase {
    private func check(_ label: String, _ text: (AppLanguage) -> String, english: String? = nil, file: StaticString = #filePath, line: UInt = #line) {
        let en = text(.en), vi = text(.vi)
        XCTAssertFalse(en.isEmpty, label, file: file, line: line)
        XCTAssertFalse(vi.isEmpty, label, file: file, line: line)
        XCTAssertNotEqual(en, vi, "\(label): vi copy missing", file: file, line: line)
        XCTAssertFalse(en.hasPrefix("reason."), "\(label): key leaked: \(en)", file: file, line: line)
        XCTAssertFalse(vi.hasPrefix("reason."), "\(label): key leaked: \(vi)", file: file, line: line)
        // Vietnamese must never be Core's English (English may coincide for short reasons).
        if let english { XCTAssertNotEqual(vi, english, "\(label): vi shows Core's raw English", file: file, line: line) }
    }

    func testEverySourceReasonHasEnglishAndVietnamese() {
        for r in SourceUnavailableReason.allSamples {
            check("\(r)", { lang in L10n.withLanguage(lang) { r.uiText } }, english: r.englishText)
        }
    }

    func testEveryWorktreeBlockReasonHasEnglishAndVietnamese() {
        for r in WorktreeBlockReason.allFixed {
            check("\(r)", { lang in L10n.withLanguage(lang) { r.uiText } }, english: r.englishText)
        }
    }

    func testEveryRuleProblemKindHasEnglishAndVietnamese() {
        for k in RuleLoadError.Kind.allCases {
            check(k.rawValue, { lang in L10n.withLanguage(lang) { k.uiText } })
        }
    }

    func testStatusCodeIsInterpolatedNotSwallowed() {
        let t = L10n.withLanguage(.vi) { SourceUnavailableReason.exitedWithStatus(.orca, 7).uiText }
        XCTAssertTrue(t.contains("7") && t.contains("Orca"), t)
    }

    func testErrorCopyPutsAppLanguageFirstAndSystemTextAsDetails() {
        struct Boom: LocalizedError { var errorDescription: String? { "system text" } }
        let m = ErrorCopy.message("Summary.", Boom())
        XCTAssertTrue(m.hasPrefix("Summary.\n"), m)
        XCTAssertTrue(m.hasSuffix("system text"), m)
    }

    func testBlockReasonKeepsOlderAuditLinesDecodable() throws {
        let old = try JSONDecoder().decode(WorktreeBlockReason.self, from: Data(#""dirty tree""#.utf8))
        XCTAssertEqual(old, .legacy("dirty tree"))
        let data = try JSONEncoder().encode(WorktreeBlockReason.cancelled)
        XCTAssertEqual(String(decoding: data, as: UTF8.self), #""cancelled""#)
        XCTAssertEqual(try JSONDecoder().decode(WorktreeBlockReason.self, from: data), .cancelled)
    }
}
