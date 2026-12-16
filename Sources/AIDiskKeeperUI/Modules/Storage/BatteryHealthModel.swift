import DiskKeeperCore
import Foundation
import Observation

/// The battery card's state (Storage screen and menu bar row). One read per appearance, cached for `ttl` (5 min). No polling.
@MainActor @Observable
final class BatteryHealthModel {
    enum State: Equatable {
        case idle, loading
        case ready(BatteryHealth)
        /// No battery (desktop Mac) or the read was refused. The views show nothing / a quiet note.
        case unavailable
    }

    private(set) var state: State = .idle

    @ObservationIgnored private let reader: any BatteryHealthReading
    @ObservationIgnored private let clock: () -> Date
    @ObservationIgnored private let ttl: TimeInterval
    @ObservationIgnored private var lastRead: Date?
    @ObservationIgnored private var task: Task<Void, Never>?

    init(reader: any BatteryHealthReading = LiveBatteryHealthReader(), clock: @escaping () -> Date = Date.init, ttl: TimeInterval = 300) {
        self.reader = reader; self.clock = clock; self.ttl = ttl
    }

    func refreshIfNeeded() {
        if task != nil { return }
        if let last = lastRead, clock().timeIntervalSince(last) < ttl { return }
        lastRead = clock()
        if state == .idle { state = .loading }
        let reader = reader
        task = Task { [weak self] in
            let result = await Task.detached(priority: .utility) { () -> State in
                reader.read().map(State.ready) ?? .unavailable
            }.value
            self?.state = result
            self?.task = nil
        }
    }

    /// Test hook: resolves when no read is running.
    func settle() async {
        while let current = task { await current.value }
    }
}
