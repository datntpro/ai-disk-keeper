import DiskKeeperCore

/// User-facing battery text, shared by the Storage card and the menu bar row. No "health score" or advice to replace
/// anything: the numbers are the battery's own report.
enum BatteryCopy {
    static var title: String { loc("battery.title", "Battery") }
    static var loading: String { loc("battery.loading", "Reading battery…") }
    static var unavailable: String { loc("battery.unavailable", "Battery data isn't available on this Mac") }
    static var charge: String { loc("battery.charge", "Charge") }
    static var capacity: String { loc("battery.capacity", "Maximum capacity") }
    static var cycles: String { loc("battery.cycles", "Charge cycles") }
    static var temperature: String { loc("battery.temperature", "Temperature") }
    static var power: String { loc("battery.power", "Power") }
    static var warning: String {
        loc("battery.warning", "The battery holds noticeably less than when it was new. macOS and Apple Support can tell you what that means for your Mac.")
    }
    static var note: String {
        loc("battery.note", "These are the battery's own readings (read-only). Maximum capacity is its current full charge compared with its design capacity.")
    }
    static func percent(_ n: Int) -> String { loc("battery.percent", "\(n)%") }
    static func cyclesOf(_ n: Int, _ design: Int) -> String { loc("battery.cyclesOf", "\(Formatting.count(n)) of about \(Formatting.count(design))") }
    static func celsius(_ t: Double) -> String { loc("battery.celsius", "\(Int(t.rounded())) °C") }
    static func powerState(_ h: BatteryHealth) -> String {
        if h.isCharging { return loc("battery.power.charging", "Charging") }
        return h.isPluggedIn ? loc("battery.power.plugged", "Plugged in, not charging") : loc("battery.power.battery", "On battery")
    }
    /// Menu bar row: "Battery 80% · capacity 82% · 264 cycles".
    static func menuBarRow(_ h: BatteryHealth) -> String {
        var parts = [title + (h.chargePercent.map { " " + percent($0) } ?? "")]
        if let m = h.maximumCapacityPercent { parts.append(loc("battery.menubar.capacity", "capacity \(m)%")) }
        parts.append(loc("battery.menubar.cycles", "\(Formatting.count(h.cycleCount)) cycles"))
        return parts.joined(separator: " · ")
    }
}
