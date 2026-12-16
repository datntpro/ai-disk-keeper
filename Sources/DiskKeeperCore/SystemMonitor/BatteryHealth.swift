import Foundation
import IOKit

/// The battery's own report (the `AppleSmartBattery` registry entry). Read-only; the serial number is not part of it
/// and is never read. A Mac without a battery has no such entry, so `read()` returns nil there.
public struct BatteryHealth: Sendable, Equatable {
    public let cycleCount: Int
    /// What the battery can hold now over what it was built to hold, whole percent. nil when the registry lacks the numbers.
    public let maximumCapacityPercent: Int?
    /// Charge now, whole percent of the current full charge (0...100).
    public let chargePercent: Int?
    public let isCharging: Bool
    public let isPluggedIn: Bool
    public let temperatureCelsius: Double?

    /// The typical design limit for Apple notebook batteries; shown as "of about 1000" next to the cycle count.
    public static let defaultDesignCycles = 1000
    /// Below this the capacity line is shown as a warning.
    public static let capacityWarningPercent = 80

    public var needsAttention: Bool { (maximumCapacityPercent ?? 100) < Self.capacityWarningPercent }

    public init(cycleCount: Int, maximumCapacityPercent: Int?, chargePercent: Int?, isCharging: Bool, isPluggedIn: Bool,
                temperatureCelsius: Double?) {
        self.cycleCount = cycleCount; self.maximumCapacityPercent = maximumCapacityPercent
        self.chargePercent = chargePercent; self.isCharging = isCharging; self.isPluggedIn = isPluggedIn
        self.temperatureCelsius = temperatureCelsius
    }

    /// Parses the registry properties. Pure, so recorded dictionaries test it. No battery entry (no cycle count) → nil.
    public init?(properties p: [String: Any]) {
        let data = p["BatteryData"] as? [String: Any] ?? [:]
        func int(_ key: String) -> Int? {
            for source in [p, data] {
                if let n = source[key] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() { return n.intValue }
            }
            return nil
        }
        func bool(_ key: String) -> Bool { (p[key] as? NSNumber)?.boolValue ?? false }
        guard let cycles = int("CycleCount"), cycles >= 0 else { return nil }
        let design = int("DesignCapacity").flatMap { $0 > 0 ? $0 : nil }
        // Apple silicon: NominalChargeCapacity is what System Settings uses. Else the raw full-charge mAh. On older
        // Macs MaxCapacity is itself in mAh; on Apple silicon it is a percentage, so it only counts above 100.
        let full = int("NominalChargeCapacity").flatMap { $0 > 0 ? $0 : nil }
            ?? int("AppleRawMaxCapacity").flatMap { $0 > 0 ? $0 : nil }
            ?? int("MaxCapacity").flatMap { $0 > 100 ? $0 : nil }
        let maximum: Int? = {
            guard let design, let full else { return nil }
            return min(max(Int((Double(full) / Double(design) * 100).rounded()), 0), 100)
        }()
        let charge = int("CurrentCapacity").flatMap { (0...100).contains($0) ? $0 : nil }
        // Temperature is in hundredths of a degree Celsius; anything outside a sane range is unknown.
        let temperature = int("Temperature").map { Double($0) / 100 }.flatMap { (-20...100).contains($0) ? $0 : nil }
        self.init(cycleCount: cycles, maximumCapacityPercent: maximum, chargePercent: charge, isCharging: bool("IsCharging"),
                  isPluggedIn: bool("ExternalConnected"), temperatureCelsius: temperature)
    }
}

/// A protocol so tests use a fake and never touch the registry.
public protocol BatteryHealthReading: Sendable {
    /// nil = this Mac has no battery, or the registry refused the read.
    func read() -> BatteryHealth?
}

/// IOKit registry read of `AppleSmartBattery`. No subprocess, no root, no writes.
public struct LiveBatteryHealthReader: BatteryHealthReading {
    public init() {}

    public func read() -> BatteryHealth? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var unmanaged: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &unmanaged, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dict = unmanaged?.takeRetainedValue() as? [String: Any] else { return nil }
        return BatteryHealth(properties: dict)
    }
}
