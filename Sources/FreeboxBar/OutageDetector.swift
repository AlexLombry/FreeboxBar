import Foundation
import Network

/// Turns up/down readings into lost/restored events. The defaults suit the internet access of the Freebox.
struct OutageDetector {
    enum Event: Equatable {
        case lost(since: Date)
        /// A reported outage is still running.
        case ongoing
        case restored
    }

    /// Minimum duration before an outage is reported: ignores micro-cuts.
    let minimumOutage: TimeInterval
    /// Past this delay without a reading (box rebooting, Mac asleep), the previous state is outdated.
    let maximumGap: TimeInterval

    init(minimumOutage: TimeInterval = 5, maximumGap: TimeInterval = 30) {
        self.minimumOutage = minimumOutage
        self.maximumGap = maximumGap
    }

    private var lastReading: Date?
    /// The connection has been seen up, so a later "down" is a real transition.
    private var armed = false
    private var downSince: Date?
    private var reported = false

    /// Returns `.lost` once per outage, when it has lasted `minimumOutage`, and `.restored` when it ends.
    /// A missing state is ignored, and so is an outage already running at the first reading.
    mutating func read(state: String?, at now: Date = Date()) -> Event? {
        guard let state else { return nil }
        if let lastReading, now.timeIntervalSince(lastReading) > maximumGap {
            self = OutageDetector(minimumOutage: minimumOutage, maximumGap: maximumGap)
        }
        lastReading = now

        if state == "up" {
            let wasReported = reported
            armed = true
            downSince = nil
            reported = false
            return wasReported ? .restored : nil
        }
        guard armed else { return nil }
        if reported { return .ongoing }
        let start = downSince ?? now
        downSince = start
        guard now.timeIntervalSince(start) >= minimumOutage else { return nil }
        reported = true
        return .lost(since: start)
    }
}

/// Tracks when the Freebox itself stops answering, while the Mac has not moved to another network.
struct BoxDetector {
    /// Failed requests take up to 16 s each, so readings are further apart than for an outage.
    private var detector = OutageDetector(minimumOutage: 60, maximumGap: 60)
    /// Gateways of the network on which the box last answered.
    private var homeGateways: Set<NWEndpoint> = []

    /// An empty `gateways` counts as a silent box: its Wi-Fi goes down with it.
    mutating func read(reachable: Bool, gateways: Set<NWEndpoint>, at now: Date = Date()) -> OutageDetector.Event? {
        if reachable {
            homeGateways = gateways
        } else if !gateways.isEmpty, gateways.isDisjoint(with: homeGateways) {
            self = BoxDetector()
            return nil
        }
        return detector.read(state: reachable ? "up" : "down", at: now)
    }
}
