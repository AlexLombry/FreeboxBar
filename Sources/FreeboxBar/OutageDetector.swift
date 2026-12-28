import Foundation

/// Tracks when the Freebox loses and recovers its internet access.
struct OutageDetector {
    enum Event: Equatable {
        case lost(since: Date)
        /// A reported outage is still running.
        case ongoing
        case restored
    }

    /// Minimum duration before an outage is reported: ignores micro-cuts.
    static let minimumOutage: TimeInterval = 5
    /// Past this delay without a reading (box rebooting, Mac asleep), the previous state is outdated.
    static let maximumGap: TimeInterval = 30

    private var lastReading: Date?
    /// The connection has been seen up, so a later "down" is a real transition.
    private var armed = false
    private var downSince: Date?
    private var reported = false

    /// Returns `.lost` once per outage, when it has lasted `minimumOutage`, and `.restored` when it ends.
    /// A missing state is ignored, and so is an outage already running at the first reading.
    mutating func read(state: String?, at now: Date = Date()) -> Event? {
        guard let state else { return nil }
        if let lastReading, now.timeIntervalSince(lastReading) > Self.maximumGap {
            self = OutageDetector()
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
        guard now.timeIntervalSince(start) >= Self.minimumOutage else { return nil }
        reported = true
        return .lost(since: start)
    }
}
