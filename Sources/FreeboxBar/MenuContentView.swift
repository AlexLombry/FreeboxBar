import Charts
import SwiftUI
import UniformTypeIdentifiers

struct MenuContentView: View {
    @Bindable var store: FreeboxStore

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            Divider()
            switch store.phase {
            case .starting:
                HStack { ProgressView().controlSize(.small); Text("Connexion à la Freebox…") }
                    .frame(maxWidth: .infinity, minHeight: 60)
            case .unpaired(let message):
                PairingView(message: message) { store.startPairing() }
            case .pairing:
                PairingPendingView { store.cancelPairing() }
            case .unreachable(let message):
                ErrorView(title: "Freebox injoignable", message: message) { store.refreshNow() }
            case .rejected:
                ErrorView(
                    title: "Accès refusé par la Freebox",
                    message: "Ce Mac est peut-être connecté à une autre Freebox : l'appairage est conservé et l'app se reconnectera chez vous. Si l'accès a été révoqué, oubliez l'appairage puis recommencez-le.",
                    onForget: confirmForget,
                    onRetry: { store.refreshNow() })
            case .connected:
                BoundedScrollView { StatsView(store: store) }
            }
            if let error = store.launchAtLoginError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange)
            }
            Divider()
            footer
        }
        .padding(14)
        .frame(width: 360)
    }

    /// An alert rather than a SwiftUI dialog: the transient popover may close while the user answers.
    private func confirmForget() {
        let alert = NSAlert()
        alert.messageText = "Oublier l'appairage ?"
        alert.informativeText = "Pour réutiliser FreeboxBar, il faudra valider une nouvelle demande sur l'écran de la Freebox Server."
        alert.addButton(withTitle: "Oublier").hasDestructiveAction = true
        alert.addButton(withTitle: "Annuler")
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn { store.forgetPairing() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "wifi.router.fill")
                .font(.title2)
                .foregroundStyle(.red)
            VStack(alignment: .leading, spacing: 2) {
                Text(store.system?.modelName ?? store.apiInfo?.boxModelName ?? "Freebox")
                    .font(.headline)
                if let c = store.connection {
                    Text([c.media?.uppercased(), c.ipv4].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
            Spacer()
            if let c = store.connection, store.phase == .connected {
                StatusPill(up: c.isUp, stale: store.isStale)
            }
        }
    }

    private var footer: some View {
        HStack {
            Button {
                NSWorkspace.shared.open(URL(string: FreeboxAPI.host)!)
            } label: {
                Label("Freebox OS", systemImage: "safari")
            }
            Spacer()
            Menu {
                Picker("Rafraîchissement", selection: $store.refreshInterval) {
                    Text("1 s").tag(1.0)
                    Text("2 s").tag(2.0)
                    Text("5 s").tag(5.0)
                    Text("10 s").tag(10.0)
                }
                Picker("Barre de menus", selection: $store.labelMode) {
                    ForEach(LabelMode.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Lancer au démarrage", isOn: $store.launchAtLogin)
                Divider()
                Button("Actualiser maintenant") { store.refreshNow() }
                if store.isPaired {
                    Button("Oublier l'appairage…", action: confirmForget)
                }
            } label: {
                Image(systemName: "gearshape")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            Button("Quitter") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
        .buttonStyle(.borderless)
        .font(.callout)
    }
}

// MARK: - Bounded scrolling

/// Takes the height of its content, up to the space available on screen;
/// beyond that the content scrolls (the header and footer stay visible).
private struct BoundedScrollView<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var contentHeight: CGFloat = 0

    /// Screen minus the menu bar, the header, the footer and a margin.
    private var maxHeight: CGFloat {
        let screen = NSScreen.main?.visibleFrame.height ?? 800
        return max(screen - 160, 240)
    }

    var body: some View {
        let scrolls = contentHeight > maxHeight
        ScrollView(.vertical) {
            content
                .padding(.trailing, scrolls ? 12 : 0) // room for the scroll bar
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(max(contentHeight, 1), maxHeight))
    }
}

// MARK: - Statistics

private struct StatsView: View {
    let store: FreeboxStore

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let warning = store.warning {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange)
            }
            if store.isStale, let date = store.lastUpdate {
                Text("Dernières données reçues à \(date.formatted(date: .omitted, time: .standard))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let c = store.connection {
                HStack(spacing: 12) {
                    RateTile(title: "Descendant", symbol: "arrow.down", color: .blue,
                             rate: c.rateDownBits, max: c.bandwidthDown)
                    RateTile(title: "Montant", symbol: "arrow.up", color: .green,
                             rate: c.rateUpBits, max: c.bandwidthUp)
                }
                RateChart(samples: store.history)
                InfoSection("Depuis le démarrage") {
                    InfoRow("Reçu", Fmt.bytes(c.bytesDown))
                    InfoRow("Envoyé", Fmt.bytes(c.bytesUp))
                }
            }
            if let s = store.system {
                InfoSection("Système") {
                    if let up = s.uptimeVal { InfoRow("Allumée depuis", Fmt.duration(up)) }
                    if let fw = s.firmwareVersion { InfoRow("Firmware", fw) }
                    ForEach(s.sensors) { sensor in
                        if let v = sensor.value { InfoRow(sensor.name, "\(Int(v.rounded())) °C") }
                    }
                    ForEach(s.fans) { fan in
                        if let v = fan.value { InfoRow(fan.name, "\(Int(v)) tr/min") }
                    }
                }
            }
            if let f = store.ftth, f.sfpPresent == true {
                InfoSection("Fibre") {
                    if let link = f.link { InfoRow("Lien optique", link ? "Actif" : "Inactif") }
                    if let rx = f.rxDbm { InfoRow("Puissance reçue", "\(rx.formatted(.number.precision(.fractionLength(2)))) dBm") }
                    if let tx = f.txDbm { InfoRow("Puissance émise", "\(tx.formatted(.number.precision(.fractionLength(2)))) dBm") }
                }
            }
            DevicesSection(hosts: store.activeHosts)
            OutagesSection(log: store.outageLog, isOngoing: store.isOutageOngoing)
        }
    }
}

private struct StatusPill: View {
    let up: Bool
    let stale: Bool

    private var color: Color { stale ? .orange : up ? .green : .red }

    var body: some View {
        Text(stale ? "Injoignable" : up ? "En ligne" : "Hors ligne")
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(color.opacity(0.18), in: Capsule())
            .foregroundStyle(color)
    }
}

private struct RateTile: View {
    let title: String
    let symbol: String
    let color: Color
    let rate: Double
    let max: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: symbol)
                .font(.caption).foregroundStyle(.secondary)
            Text(Fmt.bits(rate))
                .font(.title3.weight(.semibold)).monospacedDigit()
            if max > 0 {
                ProgressView(value: min(rate / max, 1))
                    .tint(color)
                Text("max \(Fmt.bits(max))")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct RateChart: View {
    let samples: [RateSample]

    /// Labels start at their grid line: too close to the right edge, they would be truncated.
    private func hasRoomForLabel(at date: Date) -> Bool {
        guard let first = samples.first?.date, let last = samples.last?.date else { return false }
        return last.timeIntervalSince(date) > last.timeIntervalSince(first) * 0.15
    }

    var body: some View {
        Chart {
            ForEach(samples) { s in
                AreaMark(x: .value("Heure", s.date), y: .value("Mb/s", s.down / 1e6))
                    .foregroundStyle(.blue.opacity(0.2))
                LineMark(x: .value("Heure", s.date), y: .value("Mb/s", s.down / 1e6), series: .value("Sens", "↓"))
                    .foregroundStyle(.blue)
                LineMark(x: .value("Heure", s.date), y: .value("Mb/s", s.up / 1e6), series: .value("Sens", "↑"))
                    .foregroundStyle(.green)
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .minute)) { value in
                AxisGridLine()
                if let date = value.as(Date.self), hasRoomForLabel(at: date) {
                    AxisValueLabel(format: .dateTime.hour().minute())
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let v = value.as(Double.self) {
                        Text(v.formatted(.number.precision(.fractionLength(v.rounded() == v ? 0 : 1))))
                    }
                }
            }
        }
        .chartYAxisLabel("Mb/s")
        .frame(height: 110)
        .overlay {
            if samples.count < 2 {
                Text("Collecte des mesures…").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct DevicesSection: View {
    let hosts: [LanHost]
    @State private var expanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(hosts) { host in
                    HStack(spacing: 8) {
                        Image(systemName: icon(for: host.hostType))
                            .frame(width: 18)
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(host.name).lineLimit(1)
                            if let ip = host.ipv4 {
                                Text(ip).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if host.connectivity == "wifi" {
                            if let band = host.wifiBand {
                                Text(band).font(.caption2).foregroundStyle(.secondary)
                            }
                            Image(systemName: "wifi")
                                .foregroundStyle(.secondary)
                                .help(host.wifiSignal.map { "Signal : \($0) dBm" } ?? "Wi-Fi")
                        } else if host.connectivity == "ethernet" {
                            Image(systemName: "cable.connector")
                                .foregroundStyle(.secondary)
                                .help("Ethernet")
                        }
                    }
                    .font(.callout)
                }
            }
            .padding(.top, 6)
        } label: {
            Text("Appareils connectés (\(hosts.count))")
                .font(.subheadline.weight(.semibold))
                .contentShape(Rectangle())
                .onTapGesture { withAnimation { expanded.toggle() } }
        }
    }

    private func icon(for type: String?) -> String {
        switch type {
        case "smartphone": "iphone"
        case "tablet": "ipad"
        case "laptop": "laptopcomputer"
        case "workstation": "desktopcomputer"
        case "television", "multimedia_device": "tv"
        case "freebox_player", "freebox_mini", "freebox_delta", "freebox_hd", "freebox_pop": "play.tv"
        case "freebox_wifi", "repeater": "wifi.router"
        case "nas": "externaldrive"
        case "printer": "printer"
        case "car": "car"
        case "watch": "applewatch"
        case "vg_console": "gamecontroller"
        case "ip_camera": "web.camera"
        case "networking_device": "network"
        default: "questionmark.circle"
        }
    }
}

private struct OutagesSection: View {
    let log: OutageLog
    let isOngoing: Bool
    @State private var expanded = false
    @State private var exportError: String?

    private static let displayed = 10

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading) {
                if log.outages.isEmpty {
                    Text("Aucune coupure observée.").font(.callout).foregroundStyle(.secondary)
                } else {
                    ForEach(log.outages.suffix(Self.displayed).reversed()) { outage in
                        InfoRow(outage.start.formatted(date: .abbreviated, time: .shortened), status(of: outage))
                    }
                    Button("Exporter tout en CSV…", systemImage: "square.and.arrow.up", action: export)
                        .buttonStyle(.borderless)
                        .font(.callout)
                }
                if let exportError {
                    Label(exportError, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Button("Coupures Internet (\(log.outages.count))") { withAnimation { expanded.toggle() } }
                .buttonStyle(.plain)
                .font(.subheadline.weight(.semibold))
        }
    }

    private func status(of outage: Outage) -> String {
        if isOngoing, outage.id == log.outages.last?.id { return "en cours" }
        let duration = Fmt.duration(Int(outage.duration.rounded()))
        return outage.end == nil ? "au moins \(duration)" : duration
    }

    private func export() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "coupures-freebox.csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Data(log.csv.utf8).write(to: url, options: .atomic)
            exportError = nil
        } catch {
            exportError = "Export impossible : \(error.localizedDescription)"
        }
    }
}

private struct InfoSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline.weight(.semibold))
            content
        }
    }
}

private struct InfoRow: View {
    let label: String
    let value: String
    init(_ label: String, _ value: String) { self.label = label; self.value = value }

    var body: some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).monospacedDigit().textSelection(.enabled)
        }
        .font(.callout)
    }
}

// MARK: - Pairing and errors

private struct PairingView: View {
    let message: String?
    let onPair: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Autoriser FreeboxBar").font(.headline)
            Text("L'application doit être autorisée une seule fois. Cliquez sur « Appairer », puis validez la demande avec les flèches de l'écran de votre Freebox Server.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let message {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button("Appairer", action: onPair)
                .buttonStyle(.borderedProminent)
                .frame(maxWidth: .infinity)
        }
    }
}

private struct PairingPendingView: View {
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text("Validez la demande sur l'écran de la Freebox Server…")
                .multilineTextAlignment(.center)
            Button("Annuler", action: onCancel)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct ErrorView: View {
    let title: String
    let message: String
    var onForget: (() -> Void)?
    let onRetry: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "wifi.exclamationmark").font(.title)
                .foregroundStyle(.orange)
            Text(title).font(.headline)
            Text(message).font(.caption).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if let onForget { Button("Oublier l'appairage…", action: onForget) }
                Button("Réessayer", action: onRetry)
            }
        }
        .frame(maxWidth: .infinity)
    }
}
