import Foundation

/// A process's rate between two samples, in bytes per second.
public struct AppNetworkProcessRate: Sendable, Hashable {
    public let pid: Int32
    public let name: String
    public let down: Double
    public let up: Double

    public init(pid: Int32, name: String, down: Double, up: Double) {
        self.pid = pid
        self.name = name
        self.down = down
        self.up = up
    }
}

/// Which app a process belongs to: rates with the same `id` are summed.
public struct AppNetworkOwner: Sendable, Hashable {
    public let id: String
    public let name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

public struct AppNetworkUsage: Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    /// The lowest pid of the group: the last tie-breaker.
    public let pid: Int32
    public let down: Double
    public let up: Double

    public init(id: String, name: String, pid: Int32, down: Double, up: Double) {
        self.id = id
        self.name = name
        self.pid = pid
        self.down = down
        self.up = up
    }
}

/// Pure: counter deltas, grouping by owner and the top five.
public enum AppNetworkRanking {
    public static let limit = 5
    /// Groups below this (down + up, bytes per second) are not listed.
    public static let minimumRate = 1000.0

    private struct Key: Hashable {
        let pid: Int32
        let name: String
    }

    /// Only processes with traffic. A process without a previous reading (new, or a reused pid with another name) has
    /// no rate yet. A counter that went down (closed flows can drop out of it) counts as zero.
    public static func rates(previous: [NettopRow], current: [NettopRow], elapsed: Duration) -> [AppNetworkProcessRate] {
        let parts = elapsed.components
        let seconds = Double(parts.seconds) + Double(parts.attoseconds) / 1e18
        guard seconds > 0 else { return [] }
        let before = Dictionary(previous.map { (Key(pid: $0.pid, name: $0.name), $0) }, uniquingKeysWith: { a, _ in a })
        return current.compactMap { row in
            guard let old = before[Key(pid: row.pid, name: row.name)] else { return nil }
            let down = row.bytesIn > old.bytesIn ? Double(row.bytesIn - old.bytesIn) / seconds : 0
            let up = row.bytesOut > old.bytesOut ? Double(row.bytesOut - old.bytesOut) / seconds : 0
            guard down + up > 0 else { return nil }
            return AppNetworkProcessRate(pid: row.pid, name: row.name, down: down, up: up)
        }
    }

    /// Descending by down + up; ties by name, then pid, so the order is stable.
    public static func top(_ rates: [AppNetworkProcessRate], owner: (AppNetworkProcessRate) -> AppNetworkOwner) -> [AppNetworkUsage] {
        var groups: [String: AppNetworkUsage] = [:]
        for rate in rates {
            let o = owner(rate)
            let g = groups[o.id]
            groups[o.id] = AppNetworkUsage(id: o.id, name: g?.name ?? o.name, pid: min(g?.pid ?? rate.pid, rate.pid),
                                           down: (g?.down ?? 0) + rate.down, up: (g?.up ?? 0) + rate.up)
        }
        return groups.values.filter { $0.down + $0.up >= minimumRate }.sorted {
            let (a, b) = ($0.down + $0.up, $1.down + $1.up)
            if a != b { return a > b }
            return $0.name != $1.name ? $0.name < $1.name : $0.pid < $1.pid
        }.prefix(limit).map { $0 }
    }
}
