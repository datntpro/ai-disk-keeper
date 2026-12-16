import XCTest
@testable import DiskKeeperCore

final class BatteryHealthTests: XCTestCase {
    /// Shape recorded from an Apple silicon MacBook (AppleSmartBattery); serial and identifiers dropped.
    private let appleSilicon: [String: Any] = [
        "CycleCount": 264, "CurrentCapacity": 80, "MaxCapacity": 100, "IsCharging": false, "ExternalConnected": true,
        "Temperature": 3041, "FullyCharged": false,
        "BatteryData": ["DesignCapacity": 6075, "NominalChargeCapacity": 5014, "AppleRawMaxCapacity": 4864, "MaxCapacity": 100],
    ]

    func testAppleSiliconUsesNominalChargeCapacityOverDesign() throws {
        let h = try XCTUnwrap(BatteryHealth(properties: appleSilicon))
        XCTAssertEqual(h.cycleCount, 264)
        XCTAssertEqual(h.maximumCapacityPercent, 83)   // 5014 / 6075
        XCTAssertEqual(h.chargePercent, 80)
        XCTAssertFalse(h.isCharging)
        XCTAssertTrue(h.isPluggedIn)
        XCTAssertEqual(try XCTUnwrap(h.temperatureCelsius), 30.41, accuracy: 0.001)
        XCTAssertFalse(h.needsAttention)
    }

    func testIntelStyleUsesTopLevelMilliampHours() throws {
        let h = try XCTUnwrap(BatteryHealth(properties: [
            "CycleCount": 900, "DesignCapacity": 8000, "MaxCapacity": 5600, "CurrentCapacity": 2800, "IsCharging": true,
        ]))
        XCTAssertEqual(h.maximumCapacityPercent, 70)
        XCTAssertNil(h.chargePercent, "mAh current capacity is not a percentage")
        XCTAssertTrue(h.isCharging)
        XCTAssertTrue(h.needsAttention, "below 80 %")
    }

    func testMaxCapacityOfAHundredIsAPercentageNotMilliamps() throws {
        let h = try XCTUnwrap(BatteryHealth(properties: ["CycleCount": 1, "DesignCapacity": 6000, "MaxCapacity": 100]))
        XCTAssertNil(h.maximumCapacityPercent)
    }

    func testCapacityIsClampedAndMissingNumbersAreNil() throws {
        let over = try XCTUnwrap(BatteryHealth(properties: ["CycleCount": 0, "DesignCapacity": 1000, "NominalChargeCapacity": 1200]))
        XCTAssertEqual(over.maximumCapacityPercent, 100)
        let none = try XCTUnwrap(BatteryHealth(properties: ["CycleCount": 5]))
        XCTAssertNil(none.maximumCapacityPercent)
        XCTAssertFalse(none.needsAttention, "no data is not a warning")
    }

    func testNoCycleCountMeansNoBattery() {
        XCTAssertNil(BatteryHealth(properties: [:]))
        XCTAssertNil(BatteryHealth(properties: ["CycleCount": -1]))
        XCTAssertNil(BatteryHealth(properties: ["CycleCount": true]), "a boolean is not a count")
    }

    func testImplausibleTemperatureIsUnknown() throws {
        var p = appleSilicon
        p["Temperature"] = 65_535
        XCTAssertNil(try XCTUnwrap(BatteryHealth(properties: p)).temperatureCelsius)
    }
}
