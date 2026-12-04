import AppKit
import DiskKeeperCore
import Foundation
import Observation

/// The popover's "apps using the network" rows. Runs only while the scheduler says so; names and rates stay in
/// memory and are dropped as soon as it stops.
@MainActor
@Observable
final class AppNetworkModel {
    struct Row: Identifiable {
        let usage: AppNetworkUsage
        let icon: NSImage?
        var id: String { usage.id }
    }

    static let interval: Duration = .seconds(4)

    private(set) var rows: [Row] = []
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private let sampler: AppNetworkSampler
    @ObservationIgnored private let resolver: any AppIdentityResolving
    @ObservationIgnored private let clock: () -> Duration
    @ObservationIgnored private let sleeper: @Sendable (Duration) async -> Void
    /// The last good reading; the first one after a start is only the baseline.
    @ObservationIgnored private var baseline: (rows: [NettopRow], at: Duration)?

    init(sampler: AppNetworkSampler = AppNetworkSampler(), resolver: any AppIdentityResolving = LiveAppIdentityResolver(),
         clock: @escaping () -> Duration = MonitorScheduler.liveClock,
         sleeper: @escaping @Sendable (Duration) async -> Void = { await MonitorScheduler.liveSleep($0) }) {
        self.sampler = sampler
        self.resolver = resolver
        self.clock = clock
        self.sleeper = sleeper
    }

    var isActive: Bool { loop != nil }

    func setActive(_ active: Bool) {
        guard active != isActive else { return }
        if active {
            loop = Task { [weak self, sleeper] in
                while !Task.isCancelled {
                    await self?.tick()
                    if Task.isCancelled || self == nil { return }
                    await sleeper(Self.interval)
                }
            }
        } else {
            loop?.cancel()   // also ends a run in flight
            loop = nil
            baseline = nil
            rows = []
            resolver.reset()
        }
    }

    /// One reading. A failed one hides the rows and keeps the baseline (rates use the real elapsed time).
    func tick() async {
        let now = clock()   // before the read, so nettop's own latency is not part of the window
        let sample = await sampler.sample()
        if Task.isCancelled { return }
        guard let sample else {
            rows = []
            return
        }
        defer { baseline = (sample, now) }
        guard let baseline else { return }
        let rates = AppNetworkRanking.rates(previous: baseline.rows, current: sample, elapsed: now - baseline.at)
        var icons: [String: NSImage] = [:]
        let top = AppNetworkRanking.top(rates) { rate in
            let identity = resolver.identity(pid: rate.pid, name: rate.name)
            icons[identity.id] = identity.icon
            return AppNetworkOwner(id: identity.id, name: identity.name)
        }
        rows = top.map { Row(usage: $0, icon: icons[$0.id]) }
    }
}
