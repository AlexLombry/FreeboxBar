import Foundation

struct Outage: Codable, Equatable, Identifiable {
    let start: Date
    /// Last time the connection was seen down.
    var lastDown: Date
    /// Nil while the outage is running, or if its end was not observed (Mac asleep, box rebooting, app closed).
    var end: Date?

    var id: Date { start }
    /// Only a minimum when `end` is nil.
    var duration: TimeInterval { (end ?? lastDown).timeIntervalSince(start) }
}

/// Outages seen by the app, oldest first, kept in a JSON file on this Mac.
struct OutageLog {
    static let defaultURL = URL.applicationSupportDirectory.appending(path: "FreeboxBar/outages.json")

    private(set) var outages: [Outage] = []
    private let url: URL

    init(url: URL = OutageLog.defaultURL) {
        self.url = url
        guard let data = try? Data(contentsOf: url) else { return }
        do {
            outages = try JSONDecoder().decode([Outage].self, from: data)
        } catch {
            // Set the unreadable file aside instead of overwriting it at the next outage.
            NSLog("Unreadable outage log: %@", String(describing: error))
            let backup = url.appendingPathExtension("\(Int(Date().timeIntervalSince1970)).bak")
            try? FileManager.default.moveItem(at: url, to: backup)
        }
    }

    mutating func record(_ event: OutageDetector.Event, at now: Date = Date()) {
        switch event {
        case .lost(let since):
            outages.append(Outage(start: since, lastDown: now))
        case .ongoing:
            guard !outages.isEmpty else { return }
            outages[outages.count - 1].lastDown = now
        case .restored:
            guard !outages.isEmpty else { return }
            outages[outages.count - 1].end = now
        }
        save()
    }

    /// Semicolons and a BOM, so that a French Excel opens it correctly.
    var csv: String {
        let format = Date.ISO8601FormatStyle(timeZone: .current)
            .year().month().day().dateTimeSeparator(.space).time(includingFractionalSeconds: false)
        let rows = outages.map { outage in
            [outage.start.formatted(format),
             outage.end?.formatted(format) ?? "",
             "\(Int(outage.duration.rounded()))",
             outage.end == nil ? "Fin non observée : durée minimale" : ""].joined(separator: ";")
        }
        return "\u{FEFF}" + (["Début;Fin;Durée (s);Remarque"] + rows).joined(separator: "\r\n") + "\r\n"
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(outages).write(to: url, options: .atomic)
        } catch {
            NSLog("Outage log not saved: %@", error.localizedDescription)
        }
    }
}
