import DiskKeeperCore
import XCTest
@testable import AIDiskKeeperUI

/// #282 items 3 and 5: the home Trash row label and the Care Scan's Trash note.
final class TrashNoteTests: XCTestCase {
    private func trash(_ bytes: Int64?, state: TrashInfo.State = .measured) -> TrashInfo {
        TrashInfo(path: "/h/.Trash", state: state, allocatedBytes: bytes, itemCount: 3)
    }

    private func overview(_ home: TrashInfo, external: [TrashInfo] = []) -> StorageOverview {
        let base = StorageFix.overview(trash: home)
        return StorageOverview(dataVolume: base.dataVolume, systemVolume: base.systemVolume, snapshots: base.snapshots,
                               trash: home, externalTrashes: external, measuredAt: base.measuredAt)
    }

    func testNoNoteBelowOneGigabyteOrWhenUnmeasured() {
        XCTAssertNil(CareHero.trashNote(nil))
        XCTAssertNil(CareHero.trashNote(overview(trash(999_999_999))))
        XCTAssertNil(CareHero.trashNote(overview(trash(nil, state: .needsFullDiskAccess))))
    }

    func testNoteSumsHomeAndExternalTrashes() throws {
        let ext = TrashInfo(path: "/Volumes/A/.Trashes/501", state: .measured, allocatedBytes: 600_000_000, itemCount: 1, volumeName: "A")
        XCTAssertNil(CareHero.trashNote(overview(trash(300_000_000), external: [])))
        let note = try XCTUnwrap(CareHero.trashNote(overview(trash(600_000_000), external: [ext])))
        XCTAssertTrue(note.contains(Formatting.bytes(1_200_000_000)), note)
        XCTAssertTrue(note.contains("Trash"), note)
    }

    func testHomeRowIsLabelledOnlyBesideVolumeRows() {
        let alone = StorageTrashCard.homeRowText(bytes: 5_000, items: 2, homeName: "Macintosh HD", hasVolumeRows: false)
        XCTAssertFalse(alone.contains("Macintosh HD"))
        let beside = StorageTrashCard.homeRowText(bytes: 5_000, items: 2, homeName: "Macintosh HD", hasVolumeRows: true)
        XCTAssertTrue(beside.hasPrefix("Macintosh HD:"), beside)
        let fallback = StorageTrashCard.homeRowText(bytes: 5_000, items: 2, homeName: nil, hasVolumeRows: true)
        XCTAssertTrue(fallback.hasPrefix("Your Trash:"), fallback)
    }

    func testTimedOutRowHasItsOwnMessageNotStrerror() {
        let message = TrashInfo.State.unavailable(errno: ETIMEDOUT).uiMessage
        XCTAssertEqual(message, "Took too long to measure; skipped.")
        XCTAssertNotEqual(message, TrashInfo.State.unavailable(errno: EIO).uiMessage)
        XCTAssertTrue(TrashInfo.State.unavailable(errno: EIO).uiMessage?.contains(String(cString: strerror(EIO))) ?? false)
    }
}
