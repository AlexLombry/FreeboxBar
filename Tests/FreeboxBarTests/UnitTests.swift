import Foundation
import Network
import Testing
@testable import FreeboxBar

private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    return try decoder.decode(type, from: Data(json.utf8))
}

struct OutageDetectorTests {
    private let start = Date(timeIntervalSinceReferenceDate: 0)

    /// Feeds (seconds, state) readings and returns the times at which an outage was reported.
    private func alerts(_ readings: [(TimeInterval, String?)]) -> [TimeInterval] {
        var detector = OutageDetector()
        var reported: [TimeInterval] = []
        for (time, state) in readings {
            if case .lost = detector.read(state: state, at: start + time) { reported.append(time) }
        }
        return reported
    }

    @Test func reportsEachOutageOnce() {
        #expect(alerts([(0, "up"), (2, "down"), (6, "down"), (7, "down"), (9, "down"),
                        (11, "up"), (13, "down"), (18, "down")]) == [7, 18])
    }

    @Test func ignoresShortOutage() {
        #expect(alerts([(0, "up"), (2, "down"), (4, "up"), (6, "down"), (8, "down")]).isEmpty)
    }

    @Test func ignoresOutageAlreadyRunningAtFirstReading() {
        #expect(alerts([(0, "down"), (10, "down")]).isEmpty)
    }

    @Test func forgetsStateAfterLongGap() {
        #expect(alerts([(0, "up"), (31, "down"), (40, "down")]).isEmpty)
    }

    @Test func ignoresMissingState() {
        #expect(alerts([(0, "up"), (2, nil), (4, "down"), (9, "down")]) == [9])
    }
}

struct BoxDetectorTests {
    private let start = Date(timeIntervalSinceReferenceDate: 0)
    private let home: Set<NWEndpoint> = [.hostPort(host: "192.168.1.254", port: 0)]
    private let elsewhere: Set<NWEndpoint> = [.hostPort(host: "172.20.10.1", port: 0)]

    /// Reads the box as up at 0 s, then as unreachable every 10 s on the given network.
    private func events(gateways: Set<NWEndpoint>, seconds: ClosedRange<Int>) -> [OutageDetector.Event] {
        var detector = BoxDetector()
        _ = detector.read(reachable: true, gateways: home, at: start)
        var events = stride(from: seconds.lowerBound, through: seconds.upperBound, by: 10).compactMap {
            detector.read(reachable: false, gateways: gateways, at: start + Double($0))
        }
        if let last = detector.read(reachable: true, gateways: home, at: start + Double(seconds.upperBound + 10)) {
            events.append(last)
        }
        return events
    }

    @Test func reportsSilentBoxAfterOneMinuteThenItsReturn() {
        #expect(events(gateways: home, seconds: 10...70) == [.lost(since: start + 10), .restored])
        #expect(events(gateways: home, seconds: 10...60).isEmpty)
    }

    /// The Wi-Fi of the box goes down with it.
    @Test func reportsSilentBoxWithoutNetwork() {
        #expect(events(gateways: [], seconds: 10...70) == [.lost(since: start + 10), .restored])
    }

    @Test func ignoresAnotherNetwork() {
        #expect(events(gateways: elsewhere, seconds: 10...300).isEmpty)
    }

    @Test func ignoresWakeUpFromSleep() {
        #expect(events(gateways: [], seconds: 3600...3900).isEmpty)
    }
}

struct OutageLogTests {
    private let start = Date(timeIntervalSinceReferenceDate: 0)

    @Test func recordsOutagesAndReloadsThem() {
        let url = URL.temporaryDirectory.appending(path: "\(UUID())/outages.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        var log = OutageLog(url: url)
        var detector = OutageDetector()
        // The second outage is cut short by a gap: its end is unknown, never guessed.
        let readings: [(TimeInterval, String)] = [
            (0, "up"), (2, "down"), (8, "down"), (20, "down"), (30, "up"),
            (40, "down"), (46, "down"), (50, "down"), (500, "up"),
        ]
        for (time, state) in readings {
            if let event = detector.read(state: state, at: start + time) { log.record(event, at: start + time) }
        }

        #expect(log.outages == [
            Outage(start: start + 2, lastDown: start + 20, end: start + 30),
            Outage(start: start + 40, lastDown: start + 50, end: nil),
        ])
        #expect(log.outages.map(\.duration) == [28, 10])
        #expect(OutageLog(url: url).outages == log.outages)

        let rows = log.csv.components(separatedBy: "\r\n")
        #expect(rows.count == 4)
        #expect(rows[1].hasSuffix(";28;"))
        #expect(rows[2].hasSuffix(";;10;Fin non observée : durée minimale"))
    }

    @Test func unreadableFileIsSetAside() throws {
        let folder = URL.temporaryDirectory.appending(path: "\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "outages.json")
        try Data("broken".utf8).write(to: url)

        #expect(OutageLog(url: url).outages.isEmpty)
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        #expect(files.count == 1)
        let backup = try #require(files.first)
        #expect(try Data(contentsOf: backup) == Data("broken".utf8))
    }
}

struct ModelTests {
    @Test func connectionToleratesMissingAndMistypedFields() throws {
        let c = try decode(ConnectionStatus.self, #"{"state":"up","rate_down":1000,"rate_up":"oops"}"#)
        #expect(c.isUp)
        #expect(c.rateDownBits == 8000)
        #expect(c.rateUpBits == 0)
        #expect(c.ipv4 == nil)
    }

    @Test func systemFallsBackToLegacySensors() throws {
        let s = try decode(SystemInfo.self, #"{"temp_cpum":55,"fan_rpm":2100}"#)
        #expect(s.sensors.map(\.value) == [55])
        #expect(s.fans.map(\.value) == [2100])
    }

    @Test func sensorsAreSortedByName() throws {
        let s = try decode(SystemInfo.self, """
            {"sensors":[{"id":"a","name":"CPU 10"},{"id":"b","name":"CPU 3"},{"id":"c","name":"CPU 0"}]}
            """)
        #expect(s.sensors.map(\.name) == ["CPU 0", "CPU 3", "CPU 10"])
    }

    @Test func malformedHostDoesNotDropTheOthers() throws {
        let hosts = try decode([Lossy<LanHost>].self, #"[{"id":"a","primary_name":"Mac"},{"active":true}]"#)
        #expect(hosts.compactMap(\.value).map(\.name) == ["Mac"])
    }

    @Test func hostPrefersAnnouncedNameOverIdentifier() throws {
        let host = try decode(LanHost.self, """
            {"id":"x","primary_name":"00178821b449","names":[
              {"name":"hue-dhcp","source":"dhcp"},
              {"name":"Hue Bridge (192.168.1.136)","source":"upnp"}]}
            """)
        #expect(host.name == "Hue Bridge")
    }

    @Test func majorVersion() throws {
        let info = try decode(ApiVersion.self, #"{"api_base_url":"/api/","api_version":"16.2"}"#)
        #expect(info.majorVersion == "16")
    }
}

struct FormatterTests {
    /// Decimal separators depend on the locale, so only locale-independent outputs are checked.
    @Test func pickUnits() {
        #expect(Fmt.bits(999) == "999 b/s")
        #expect(Fmt.bits(5_000) == "5 kb/s")
        #expect(Fmt.bits(250_000_000) == "250 Mb/s")
        #expect(Fmt.compactBits(12_000_000) == "12M")
        #expect(Fmt.compactBits(2_500_000_000).hasSuffix("G"))
    }
}
