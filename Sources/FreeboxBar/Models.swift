import Foundation

// MARK: - Freebox OS response envelope

struct FbxResponse<T: Decodable>: Decodable {
    let success: Bool
    let result: T?
    let errorCode: String?
    let msg: String?

    private enum CodingKeys: String, CodingKey { case success, result, errorCode, msg }

    /// Errors carry a `result` of another shape (a refused login returns a new challenge): only read it on success.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        success = try c.decode(Bool.self, forKey: .success)
        result = success ? try c.decodeIfPresent(T.self, forKey: .result) : nil
        errorCode = c.lenient(String.self, .errorCode)
        msg = c.lenient(String.self, .msg)
    }
}

/// Decodes an element without failing the whole array when one is malformed.
struct Lossy<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

extension KeyedDecodingContainer {
    /// Lenient decoding: returns nil when the key is missing or has another type.
    func lenient<T: Decodable>(_ type: T.Type, _ key: Key) -> T? {
        try? decodeIfPresent(type, forKey: key)
    }
}

// MARK: - Discovery and authentication

struct ApiVersion: Decodable, Sendable {
    let apiBaseUrl: String
    let apiVersion: String
    let boxModelName: String?
    let deviceName: String?
    let deviceType: String?

    var majorVersion: String { String(apiVersion.split(separator: ".").first ?? "8") }
}

struct AuthorizeResult: Decodable, Sendable {
    let appToken: String
    let trackId: Int
}

struct AuthorizeStatus: Decodable, Sendable {
    let status: String
}

struct LoginChallenge: Decodable, Sendable {
    let challenge: String
}

struct SessionResult: Decodable, Sendable {
    let sessionToken: String
}

// MARK: - Connection

struct ConnectionStatus: Decodable, Sendable {
    let state: String?
    let type: String?
    let media: String?
    let ipv4: String?
    let ipv6: String?
    /// Current rates in bytes/s.
    let rateDown: Double
    let rateUp: Double
    /// Maximum bandwidth in bits/s.
    let bandwidthDown: Double
    let bandwidthUp: Double
    /// Total volumes since startup, in bytes.
    let bytesDown: Int64
    let bytesUp: Int64

    var rateDownBits: Double { rateDown * 8 }
    var rateUpBits: Double { rateUp * 8 }
    var isUp: Bool { state == "up" }

    private enum CodingKeys: String, CodingKey {
        case state, type, media, ipv4, ipv6, rateDown, rateUp, bandwidthDown, bandwidthUp, bytesDown, bytesUp
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        state = c.lenient(String.self, .state)
        type = c.lenient(String.self, .type)
        media = c.lenient(String.self, .media)
        ipv4 = c.lenient(String.self, .ipv4)
        ipv6 = c.lenient(String.self, .ipv6)
        rateDown = c.lenient(Double.self, .rateDown) ?? 0
        rateUp = c.lenient(Double.self, .rateUp) ?? 0
        bandwidthDown = c.lenient(Double.self, .bandwidthDown) ?? 0
        bandwidthUp = c.lenient(Double.self, .bandwidthUp) ?? 0
        bytesDown = c.lenient(Int64.self, .bytesDown) ?? 0
        bytesUp = c.lenient(Int64.self, .bytesUp) ?? 0
    }
}

// MARK: - System

struct Sensor: Decodable, Sendable, Identifiable {
    let id: String
    let name: String
    let value: Double?

    private enum CodingKeys: String, CodingKey { case id, name, value }

    init(id: String, name: String, value: Double?) {
        self.id = id; self.name = name; self.value = value
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.lenient(String.self, .id) ?? UUID().uuidString
        name = c.lenient(String.self, .name) ?? id
        value = c.lenient(Double.self, .value)
    }
}

struct SystemInfo: Decodable, Sendable {
    let firmwareVersion: String?
    let uptimeVal: Int?
    let uptime: String?
    let boardName: String?
    let serial: String?
    let modelName: String?
    let sensors: [Sensor]
    let fans: [Sensor]

    private enum CodingKeys: String, CodingKey {
        case firmwareVersion, uptimeVal, uptime, boardName, serial, modelInfo, sensors, fans
        case tempCpum, tempCpub, tempSw, fanRpm
    }
    private struct ModelInfo: Decodable { let prettyName: String? }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        firmwareVersion = c.lenient(String.self, .firmwareVersion)
        uptimeVal = c.lenient(Int.self, .uptimeVal)
        uptime = c.lenient(String.self, .uptime)
        boardName = c.lenient(String.self, .boardName)
        serial = c.lenient(String.self, .serial)
        modelName = c.lenient(ModelInfo.self, .modelInfo)?.prettyName

        var sensors = (c.lenient([Lossy<Sensor>].self, .sensors) ?? []).compactMap(\.value)
        var fans = (c.lenient([Lossy<Sensor>].self, .fans) ?? []).compactMap(\.value)
        // Older API versions: flat fields.
        if sensors.isEmpty {
            let legacy: [(CodingKeys, String)] = [(.tempCpum, "CPU M"), (.tempCpub, "CPU B"), (.tempSw, "Switch")]
            sensors = legacy.compactMap { key, name in
                c.lenient(Double.self, key).map { Sensor(id: key.stringValue, name: name, value: $0) }
            }
        }
        if fans.isEmpty, let rpm = c.lenient(Double.self, .fanRpm) {
            fans = [Sensor(id: "fan", name: "Ventilateur", value: rpm)]
        }
        // The box returns them in no particular order.
        self.sensors = sensors.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        self.fans = fans.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

// MARK: - Fibre (SFP module)

struct FtthStatus: Decodable, Sendable {
    let sfpPresent: Bool?
    let link: Bool?
    /// Optical powers in hundredths of dBm.
    let sfpPwrRx: Double?
    let sfpPwrTx: Double?
    let sfpModel: String?

    private enum CodingKeys: String, CodingKey { case sfpPresent, link, sfpPwrRx, sfpPwrTx, sfpModel }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sfpPresent = c.lenient(Bool.self, .sfpPresent)
        link = c.lenient(Bool.self, .link)
        sfpPwrRx = c.lenient(Double.self, .sfpPwrRx)
        sfpPwrTx = c.lenient(Double.self, .sfpPwrTx)
        sfpModel = c.lenient(String.self, .sfpModel)
    }

    var rxDbm: Double? { sfpPwrRx.map { $0 / 100 } }
    var txDbm: Double? { sfpPwrTx.map { $0 / 100 } }
}

// MARK: - Local network devices

struct LanHost: Decodable, Sendable, Identifiable {
    let id: String
    let name: String
    let hostType: String?
    let active: Bool
    let vendorName: String?
    let ipv4: String?
    let connectivity: String?
    let wifiBand: String?
    let wifiSignal: Int?

    private enum CodingKeys: String, CodingKey {
        case id, primaryName, primaryNameManual, names, hostType, active, vendorName, l3connectivities, accessPoint
    }
    private struct L3: Decodable { let addr: String?; let af: String?; let active: Bool? }
    private struct HostName: Decodable { let name: String?; let source: String? }
    private struct AccessPoint: Decodable {
        let connectivityType: String?
        let wifiInformation: WifiInfo?
        struct WifiInfo: Decodable { let band: String?; let signal: Int? }

        private enum CodingKeys: String, CodingKey { case connectivityType, wifiInformation }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            connectivityType = c.lenient(String.self, .connectivityType)
            wifiInformation = c.lenient(WifiInfo.self, .wifiInformation)
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        hostType = c.lenient(String.self, .hostType)
        active = c.lenient(Bool.self, .active) ?? false
        vendorName = c.lenient(String.self, .vendorName)
        let l3 = (c.lenient([Lossy<L3>].self, .l3connectivities) ?? []).compactMap(\.value)
        let v4 = l3.filter { $0.af == "ipv4" }
        ipv4 = (v4.first { $0.active == true } ?? v4.first)?.addr
        let ap = c.lenient(AccessPoint.self, .accessPoint)
        connectivity = ap?.connectivityType
        wifiBand = ap?.wifiInformation?.band.map { band in
            switch band {
            case "2d4g": "2,4 GHz"
            case "5g": "5 GHz"
            case "6g": "6 GHz"
            default: band
            }
        }
        wifiSignal = ap?.wifiInformation?.signal
        let primary = c.lenient(String.self, .primaryName) ?? ""
        let manual = c.lenient(Bool.self, .primaryNameManual) ?? false
        let names = (c.lenient([Lossy<HostName>].self, .names) ?? []).compactMap(\.value)
        name = Self.bestName(primary: primary, manual: manual, names: names) ?? vendorName ?? id
    }

    /// The default name given by the box is often a raw identifier ("00178821b449"):
    /// prefer a name announced over UPnP / mDNS.
    private static func bestName(primary: String, manual: Bool, names: [HostName]) -> String? {
        if manual || (!primary.isEmpty && !looksLikeIdentifier(primary)) { return primary }
        let priority = ["upnp", "mdns_srv", "mdns", "netbios", "dhcp"]
        let candidates = names
            .compactMap { n -> (Int, String)? in
                guard let raw = n.name else { return nil }
                // "Hue Bridge (192.168.1.136)" → "Hue Bridge"
                let cleaned = raw.replacingOccurrences(
                    of: #"\s*\(\d{1,3}(\.\d{1,3}){3}\)$"#, with: "", options: .regularExpression)
                guard !cleaned.isEmpty, !looksLikeIdentifier(cleaned) else { return nil }
                return (priority.firstIndex(of: n.source ?? "") ?? priority.count, cleaned)
            }
            .sorted { $0.0 < $1.0 }
        return candidates.first?.1 ?? (primary.isEmpty ? nil : primary)
    }

    /// MAC address or meaningless hexadecimal string.
    private static func looksLikeIdentifier(_ s: String) -> Bool {
        let hex = s.replacingOccurrences(of: "[:\\-]", with: "", options: .regularExpression)
        return hex.count >= 10 && hex.allSatisfy(\.isHexDigit)
    }
}

// MARK: - Chart history

struct RateSample: Identifiable, Sendable {
    let id = UUID()
    let date: Date
    let down: Double // bits/s
    let up: Double   // bits/s
}
