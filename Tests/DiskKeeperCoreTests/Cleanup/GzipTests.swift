import Darwin
import Foundation
import XCTest
@testable import DiskKeeperCore

final class GzipTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("GzipTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: dir)
    }

    private func roundTrip(_ data: Data, gunzipCheck: Bool = true) throws {
        let src = dir.appendingPathComponent("in-\(UUID().uuidString).bin")
        let gz = dir.appendingPathComponent("out-\(UUID().uuidString).gz")
        let dst = dir.appendingPathComponent("back-\(UUID().uuidString).bin")
        try data.write(to: src)

        let srcFD = Darwin.open(src.path, O_RDONLY)
        XCTAssertGreaterThanOrEqual(srcFD, 0)
        let gzFD = Darwin.open(gz.path, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
        XCTAssertGreaterThanOrEqual(gzFD, 0)
        let comp = try Gzip.compressStream(from: srcFD, to: gzFD)
        _ = Darwin.close(srcFD)
        _ = Darwin.close(gzFD)

        XCTAssertEqual(comp.originalBytes, Int64(data.count))

        let verifyFD = Darwin.open(gz.path, O_RDONLY)
        let dstFD = Darwin.open(dst.path, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
        let decomp = try Gzip.decompressStream(from: verifyFD, to: dstFD)
        _ = Darwin.close(verifyFD)
        _ = Darwin.close(dstFD)

        XCTAssertEqual(decomp.decompressedBytes, Int64(data.count))
        XCTAssertEqual(decomp.decompressedSHA256, comp.originalSHA256)
        XCTAssertEqual(try Data(contentsOf: dst), data)

        if gunzipCheck {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/gunzip")
            p.arguments = ["-t", gz.path]
            try p.run()
            p.waitUntilExit()
            XCTAssertEqual(p.terminationStatus, 0, "gunzip -t failed for \(data.count) bytes")
        }
    }

    func testEmptyAndTinyRoundTripWithGunzipInterop() throws {
        try roundTrip(Data())
        try roundTrip(Data([0x41]))
        try roundTrip(Data("{\"hello\":\"world\"}\n".utf8))
    }

    func testMultiMBRepetitiveAndRandomRoundTripWithGunzipInterop() throws {
        let line = Data("{\"type\":\"assistant\",\"text\":\"hello world repeated log line 0123456789\"}\n".utf8)
        var bigRepetitive = Data()
        bigRepetitive.reserveCapacity(3 * 1024 * 1024)
        for _ in 0..<45_000 { bigRepetitive.append(line) }
        try roundTrip(bigRepetitive)

        var random = Data(count: 1_500_000)
        random.withUnsafeMutableBytes { raw in
            for i in 0..<raw.count { raw[i] = UInt8((i * 131 + 17) & 0xFF) }
        }
        try roundTrip(random)
    }

    func testCorruptedPayloadOrTrailerFailsVerification() throws {
        let gz = dir.appendingPathComponent("bad.gz")
        let compressed = try Gzip.compress(Data(repeating: 0x42, count: 4096))
        try compressed.write(to: gz)

        // Corrupt CRC byte in trailer.
        var badCRC = compressed
        badCRC[badCRC.count - 6] ^= 0xFF
        try badCRC.write(to: gz)
        let fd1 = Darwin.open(gz.path, O_RDONLY)
        defer { _ = Darwin.close(fd1) }
        XCTAssertThrowsError(try Gzip.decompressStream(from: fd1, to: nil))

        // Trailing garbage.
        var trailing = compressed
        trailing.append(contentsOf: [0x01, 0x02])
        try trailing.write(to: gz)
        let fd2 = Darwin.open(gz.path, O_RDONLY)
        defer { _ = Darwin.close(fd2) }
        XCTAssertThrowsError(try Gzip.decompressStream(from: fd2, to: nil))
    }
}
