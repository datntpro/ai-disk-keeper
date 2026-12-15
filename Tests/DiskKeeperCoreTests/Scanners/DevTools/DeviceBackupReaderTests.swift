import Darwin
import XCTest
@testable import DiskKeeperCore

final class DeviceBackupReaderTests: XCTestCase {
    private func write(_ dict: [String: Any], to path: String) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
        try data.write(to: URL(fileURLWithPath: path))
    }

    private func folder(info: [String: Any]?, manifest: [String: Any]?) throws -> String {
        let f = try FixtureHome()
        let dir = try f.dir("Library/Application Support/MobileSync/Backup/00008030-001C5C2A3C03802E")
        if let info { try write(info, to: dir + "/Info.plist") }
        if let manifest { try write(manifest, to: dir + "/Manifest.plist") }
        keep.append(f)
        return dir
    }
    private var keep: [FixtureHome] = []

    func testReadsNameModelDateAndEncryption() throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let dir = try folder(info: ["Device Name": "Dat's iPhone", "Product Name": "iPhone 15 Pro", "Product Version": "17.5",
                                    "Last Backup Date": date],
                             manifest: ["IsEncrypted": true])
        let info = try XCTUnwrap(DeviceBackupReader.read(folder: dir))
        XCTAssertEqual(info.deviceName, "Dat's iPhone")
        XCTAssertEqual(info.productName, "iPhone 15 Pro")
        XCTAssertEqual(info.productVersion, "17.5")
        XCTAssertEqual(info.lastBackupDate, date)
        XCTAssertEqual(info.isEncrypted, true)
    }

    func testMissingManifestLeavesEncryptionUnknown() throws {
        let dir = try folder(info: ["Device Name": "iPad"], manifest: nil)
        let info = try XCTUnwrap(DeviceBackupReader.read(folder: dir))
        XCTAssertNil(info.isEncrypted)
        XCTAssertNil(info.lastBackupDate)
    }

    func testNoInfoCorruptOrNamelessPlistGivesNil() throws {
        XCTAssertNil(DeviceBackupReader.read(folder: try folder(info: nil, manifest: nil)))
        let corrupt = try folder(info: nil, manifest: nil)
        try Data("not a plist".utf8).write(to: URL(fileURLWithPath: corrupt + "/Info.plist"))
        XCTAssertNil(DeviceBackupReader.read(folder: corrupt))
        XCTAssertNil(DeviceBackupReader.read(folder: try folder(info: ["Product Name": "iPhone"], manifest: nil)))
    }

    func testSymlinkedInfoPlistIsNotFollowed() throws {
        let dir = try folder(info: nil, manifest: nil)
        let real = dir + "/real.plist"
        try write(["Device Name": "Linked"], to: real)
        symlink(real, dir + "/Info.plist")
        XCTAssertNil(DeviceBackupReader.read(folder: dir))
    }

    func testControlCharactersAreStrippedFromTheName() throws {
        let dir = try folder(info: ["Device Name": "Phone\u{202E}\n 1"], manifest: nil)
        let name = try XCTUnwrap(DeviceBackupReader.read(folder: dir)).deviceName
        XCTAssertEqual(name, "Phone 1")
    }
}
