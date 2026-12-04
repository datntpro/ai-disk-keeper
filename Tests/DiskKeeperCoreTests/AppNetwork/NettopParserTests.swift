import XCTest
@testable import DiskKeeperCore

final class NettopParserTests: XCTestCase {
    /// Shaped like real `nettop -P -L 1 -x -J bytes_in,bytes_out` output: names cut to 15 characters.
    private let fixture = """
    ,bytes_in,bytes_out,
    launchd.1,657,0,
    mDNSResponder.592,7487914,2988418,
    Microsoft Edge .1687,1200,340,
    com.apple.WebKi.5479,10,20,
    a,b.12,5,6,

    broken.99,abc,6,
    nopid,5,6,
    trailing..7,1,2,
    name.x12,1,2,
    """

    func testParsesNamesWithSpacesDotsAndCommasAndSkipsTheRest() {
        XCTAssertEqual(NettopParser.parse(Data(fixture.utf8)), [
            NettopRow(pid: 1, name: "launchd", bytesIn: 657, bytesOut: 0),
            NettopRow(pid: 592, name: "mDNSResponder", bytesIn: 7_487_914, bytesOut: 2_988_418),
            NettopRow(pid: 1687, name: "Microsoft Edge", bytesIn: 1200, bytesOut: 340),
            NettopRow(pid: 5479, name: "com.apple.WebKi", bytesIn: 10, bytesOut: 20),
            NettopRow(pid: 12, name: "a,b", bytesIn: 5, bytesOut: 6),
            NettopRow(pid: 7, name: "trailing.", bytesIn: 1, bytesOut: 2),
        ])
    }

    /// A versioned binary name keeps its dots; only the last one precedes the pid.
    func testDottedVersionName() {
        XCTAssertEqual(NettopParser.parse(Data("2.1.330.47534,1,2,\n".utf8)),
                       [NettopRow(pid: 47534, name: "2.1.330", bytesIn: 1, bytesOut: 2)])
    }

    func testGarbageNeverFails() {
        XCTAssertEqual(NettopParser.parse(Data()), [])
        XCTAssertEqual(NettopParser.parse(Data([0xFF, 0xFE, 0x2C, 0x2C, 0x2C])), [])
        XCTAssertEqual(NettopParser.parse(Data(",,,,\n.5,1,2,\n".utf8)), [])
    }
}
