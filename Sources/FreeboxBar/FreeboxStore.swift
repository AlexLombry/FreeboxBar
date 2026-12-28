import Foundation
import Network
import Observation
import ServiceManagement

enum LabelMode: String, CaseIterable, Identifiable {
    case rates, download, icon
    var id: String { rawValue }
    var title: String {
        switch self {
        case .rates: "Débits ↓ ↑"
        case .download: "Débit descendant"
        case .icon: "Icône seule"
        }
    }
}

@MainActor
@Observable
final class FreeboxStore {
    enum Phase: Equatable {
        case starting
        case unpaired(String?)
        case pairing
        case connected
        case unreachable(String)
        /// The box refused our token: access revoked, or the Mac is on someone else's Freebox network.
        case rejected
    }

    private(set) var phase: Phase = .starting
    private(set) var apiInfo: ApiVersion?
    private(set) var connection: ConnectionStatus?
    private(set) var system: SystemInfo?
    private(set) var ftth: FtthStatus?
    private(set) var hosts: [LanHost] = []
    private(set) var history: [RateSample] = []
    private(set) var lastUpdate: Date?
    /// The last refresh failed: displayed data dates back to `lastUpdate`.
    private(set) var isStale = false
    private(set) var isPaired = false
    /// Transient error while data is already displayed.
    private(set) var warning: String?
    /// Kept apart from `warning`, which every successful refresh clears.
    private(set) var launchAtLoginError: String?
    private(set) var outageLog: OutageLog
    /// The latest reading confirmed that the last logged outage is still running.
    private(set) var isOutageOngoing = false

    var refreshInterval: Double {
        didSet { UserDefaults.standard.set(refreshInterval, forKey: "refreshInterval"); restartPolling() }
    }
    var labelMode: LabelMode {
        didSet { UserDefaults.standard.set(labelMode.rawValue, forKey: "labelMode") }
    }
    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                launchAtLoginError = nil
            } catch {
                launchAtLoginError = "Lancement au démarrage : \(error.localizedDescription)"
            }
        }
    }

    static let historyDuration: TimeInterval = 5 * 60
    private static let slowRefresh: TimeInterval = 20
    /// Slower retries after a refused token, to avoid hammering a box that may not be ours.
    private static let rejectedRetry: TimeInterval = 60

    private let api: FreeboxAPI
    private let keychain: Keychain
    private var pollTask: Task<Void, Never>?
    private var pairingTask: Task<Void, Never>?
    private var lastSlowRefresh = Date.distantPast
    private var outageDetector = OutageDetector()
    private var boxDetector = BoxDetector()
    /// IPv4 gateways of the Mac's current network, empty without a network.
    private var gateways: Set<NWEndpoint> = []

    init(api: FreeboxAPI = FreeboxAPI(), keychain: Keychain = Keychain(), outageLog: OutageLog = OutageLog()) {
        self.api = api
        self.keychain = keychain
        self.outageLog = outageLog
        let interval = UserDefaults.standard.double(forKey: "refreshInterval")
        refreshInterval = interval > 0 ? interval : 2
        labelMode = LabelMode(rawValue: UserDefaults.standard.string(forKey: "labelMode") ?? "") ?? .rates

        Task { [weak self] in
            for await path in NWPathMonitor() {
                self?.gateways = Set(path.gateways.filter {
                    if case .hostPort(host: .ipv4, port: _) = $0 { true } else { false }
                })
            }
        }

        do {
            if let token = try keychain.read() {
                isPaired = true
                Task { await api.setAppToken(token); restartPolling() }
            } else {
                phase = .unpaired(nil)
            }
        } catch {
            phase = .unpaired("\(error.localizedDescription) Relancez l'app pour réessayer, ou appairez-la à nouveau.")
        }
    }

    var activeHosts: [LanHost] {
        hosts.filter(\.active).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: Refresh

    func restartPolling() {
        pollTask?.cancel()
        guard isPaired else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refresh()
                let delay = self.phase == .rejected ? Self.rejectedRetry : self.refreshInterval
                try? await Task.sleep(for: .seconds(delay))
            }
        }
    }

    func refreshNow() {
        lastSlowRefresh = .distantPast
        restartPolling()
    }

    private func refresh() async {
        do {
            if apiInfo == nil { apiInfo = try await api.discover() }
            let c = try await api.connection()
            // A cancelled refresh must not touch the state: the pairing may have been forgotten meanwhile.
            try Task.checkCancellation()
            connection = c
            trackBox(reachable: true)
            trackOutage(state: c.state)
            appendSample(c)

            if Date().timeIntervalSince(lastSlowRefresh) > Self.slowRefresh {
                async let sys = try? api.system()
                async let fibre = try? api.ftth()
                async let lan = try? api.lanHosts()
                let (s, f, h) = await (sys, fibre, lan)
                try Task.checkCancellation()
                lastSlowRefresh = Date()
                if let s { system = s }
                if let f { ftth = f }
                if let h { hosts = h }
            }
            lastUpdate = Date()
            warning = nil
            isStale = false
            phase = .connected
        } catch {
            guard !Task.isCancelled else { return }
            // Rediscover next time: the Mac may have moved to another network.
            apiInfo = nil
            isOutageOngoing = false
            // Any other error means that something answered.
            if error is URLError { trackBox(reachable: false) }
            if case FbxError.invalidAppToken = error {
                // Never delete the token here: it is still valid if this is not the paired box.
                clearData()
                phase = .rejected
            } else if connection == nil {
                phase = .unreachable(error.localizedDescription)
            } else {
                isStale = true
                warning = error.localizedDescription
            }
        }
    }

    private func trackBox(reachable: Bool) {
        switch boxDetector.read(reachable: reachable, gateways: gateways) {
        case .lost: Notifier.shared.boxUnreachable()
        case .restored: Notifier.shared.boxReachable()
        case .ongoing, nil: break
        }
    }

    private func trackOutage(state: String?) {
        let event = outageDetector.read(state: state)
        if let event { outageLog.record(event) }
        switch event {
        case .lost:
            isOutageOngoing = true
            Notifier.shared.connectionLost()
        case .ongoing:
            isOutageOngoing = true
        case .restored:
            isOutageOngoing = false
            if let outage = outageLog.outages.last { Notifier.shared.connectionRestored(after: outage.duration) }
        case nil:
            isOutageOngoing = false
        }
    }

    private func appendSample(_ c: ConnectionStatus) {
        let now = Date()
        history.append(RateSample(date: now, down: c.rateDownBits, up: c.rateUpBits))
        history.removeAll { now.timeIntervalSince($0.date) > Self.historyDuration }
    }

    // MARK: Pairing

    func startPairing() {
        pairingTask?.cancel()
        phase = .pairing
        pairingTask = Task {
            do {
                if apiInfo == nil { apiInfo = try await api.discover() }
                let device = Host.current().localizedName ?? "Mac"
                let auth = try await api.authorize(deviceName: device)
                while !Task.isCancelled {
                    let status = try await api.authorizationStatus(trackId: auth.trackId)
                    try Task.checkCancellation()
                    switch status {
                    case "granted":
                        try keychain.save(auth.appToken)
                        isPaired = true
                        await api.setAppToken(auth.appToken)
                        phase = .starting
                        restartPolling()
                        return
                    case "denied":
                        phase = .unpaired("Autorisation refusée sur la Freebox.")
                        return
                    case "timeout":
                        phase = .unpaired("Délai dépassé : la demande n'a pas été validée à temps.")
                        return
                    default:
                        try await Task.sleep(for: .seconds(1))
                    }
                }
            } catch {
                // `cancelPairing` already set the phase.
                guard !Task.isCancelled else { return }
                phase = .unpaired("Échec de l'appairage : \(error.localizedDescription)")
            }
        }
    }

    func cancelPairing() {
        pairingTask?.cancel()
        phase = .unpaired(nil)
    }

    func forgetPairing() {
        pollTask?.cancel()
        isPaired = false
        Task { await api.setAppToken(nil) }
        clearData()
        do {
            try keychain.delete()
            phase = .unpaired(nil)
        } catch {
            phase = .unpaired("Jeton non supprimé. \(error.localizedDescription)")
        }
    }

    private func clearData() {
        connection = nil; system = nil; ftth = nil; hosts = []; history = []
        lastUpdate = nil
        lastSlowRefresh = .distantPast
        outageDetector = OutageDetector()
        boxDetector = BoxDetector()
        isOutageOngoing = false
        warning = nil
        isStale = false
    }
}
