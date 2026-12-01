import DiskKeeperCore
import XCTest
@testable import AIDiskKeeperUI

final class W9CopyTests: XCTestCase {
    func testZeroBytesIsADigitNotSpelledOut() {
        for lang in [AppLanguage.en, .vi] {
            L10n.withLanguage(lang) {
                XCTAssertEqual(Formatting.bytes(0), "0 KB")
                XCTAssertFalse(LargeOldCopy.emptyBody(.gb5, .m6).contains("Zero"))
            }
        }
    }

    func testLogArchiveNoteUsesTheModuleName() {
        L10n.withLanguage(.en) { XCTAssertTrue(LogArchiveCopy.settingsNote.contains("Cleanup History")) }
        L10n.withLanguage(.vi) { XCTAssertTrue(LogArchiveCopy.settingsNote.contains("Lịch sử dọn dẹp")) }
    }
}
