import CryptoKit
import Foundation

enum FbxError: LocalizedError {
    case authRequired
    case invalidAppToken
    case api(code: String, message: String?)
    case emptyResult
    case notDiscovered

    var errorDescription: String? {
        switch self {
        case .authRequired: "Session expirée"
        case .invalidAppToken: "L'autorisation de l'application a été révoquée sur la Freebox"
        case .api(let code, let message): message.map { "\($0) (\(code))" } ?? code
        case .emptyResult: "Réponse vide de la Freebox"
        case .notDiscovered: "Freebox non détectée"
        }
    }
}

/// Client de l'API Freebox OS (https://dev.freebox.fr/sdk/os/).
actor FreeboxAPI {
    /// Identifies the pairing on the box, not the bundle: changing it would force every user to pair again.
    static let appId = "com.freeboxbar.app"
    static let appName = "FreeboxBar"
    static let appVersion = "1.0"
    /// Adresse locale de la Freebox, interceptée par la box sur le réseau local.
    static let host = "http://mafreebox.freebox.fr"
    /// Adresse vers laquelle pointe `host`, utilisée si le nom n'est plus résolu
    /// (DNS externe injoignable pendant une coupure). Déclarée aussi dans Info.plist (ATS).
    private static let fallbackHost = "http://212.27.38.253"

    private let session: URLSession
    private let decoder: JSONDecoder
    private let debug = ProcessInfo.processInfo.environment["FREEBOX_DEBUG"] != nil

    private var currentHost = FreeboxAPI.host
    private var basePath: String?
    private var appToken: String?
    private var sessionToken: String?

    init(configuration config: URLSessionConfiguration = .ephemeral) {
        config.timeoutIntervalForRequest = 8
        config.waitsForConnectivity = false
        session = URLSession(configuration: config)
        decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
    }

    func setAppToken(_ token: String?) {
        appToken = token
        sessionToken = nil
    }

    // MARK: Découverte

    func discover() async throws -> ApiVersion {
        let data = try await send(path: "/api_version")
        let info = try decoder.decode(ApiVersion.self, from: data)
        basePath = "\(info.apiBaseUrl)v\(info.majorVersion)/"
        return info
    }

    // MARK: Appairage

    func authorize(deviceName: String) async throws -> AuthorizeResult {
        let body: [String: String] = [
            "app_id": Self.appId,
            "app_name": Self.appName,
            "app_version": Self.appVersion,
            "device_name": deviceName,
        ]
        return try await request("login/authorize/", method: "POST", body: body, authenticated: false)
    }

    func authorizationStatus(trackId: Int) async throws -> String {
        let s: AuthorizeStatus = try await request("login/authorize/\(trackId)", authenticated: false)
        return s.status
    }

    // MARK: Session

    private func openSession() async throws {
        guard let appToken else { throw FbxError.invalidAppToken }
        let login: LoginChallenge = try await request("login/", authenticated: false)
        let key = SymmetricKey(data: Data(appToken.utf8))
        let mac = HMAC<Insecure.SHA1>.authenticationCode(for: Data(login.challenge.utf8), using: key)
        let password = mac.map { String(format: "%02x", $0) }.joined()
        do {
            let s: SessionResult = try await request(
                "login/session/", method: "POST",
                body: ["app_id": Self.appId, "password": password], authenticated: false)
            sessionToken = s.sessionToken
        } catch FbxError.api(let code, _) where code == "invalid_token" || code == "pending_token" {
            throw FbxError.invalidAppToken
        }
    }

    /// Appel authentifié : ouvre la session si besoin et la renouvelle une fois si elle a expiré.
    private func authed<T: Decodable>(_ path: String) async throws -> T {
        if sessionToken == nil { try await openSession() }
        do {
            return try await request(path)
        } catch FbxError.authRequired {
            try await openSession()
            return try await request(path)
        }
    }

    // MARK: Statistiques

    func connection() async throws -> ConnectionStatus { try await authed("connection/") }
    func system() async throws -> SystemInfo { try await authed("system/") }
    func ftth() async throws -> FtthStatus { try await authed("connection/ftth/") }
    func lanHosts() async throws -> [LanHost] {
        let hosts: [Lossy<LanHost>] = try await authed("lan/browser/pub/")
        return hosts.compactMap(\.value)
    }

    // MARK: HTTP

    /// Envoie la requête ; en cas d'échec réseau, bascule entre le nom et l'adresse IP de la box.
    /// Seuls les GET sont rejoués aussitôt, les autres profitent de la bascule à l'appel suivant.
    private func send(path: String, method: String = "GET", body: Data? = nil, token: String? = nil) async throws -> Data {
        func attempt() async throws -> Data {
            let host = currentHost
            guard let url = URL(string: host + path) else { throw FbxError.notDiscovered }
            var req = URLRequest(url: url)
            req.httpMethod = method
            if let body {
                req.httpBody = body
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
            if let token { req.setValue(token, forHTTPHeaderField: "X-Fbx-App-Auth") }
            do {
                return try await session.data(for: req).0
            } catch let error as URLError where error.code != .cancelled {
                currentHost = host == Self.host ? Self.fallbackHost : Self.host
                throw error
            }
        }
        do {
            return try await attempt()
        } catch let error as URLError where error.code != .cancelled && method == "GET" {
            return try await attempt()
        }
    }

    private func request<T: Decodable>(
        _ path: String, method: String = "GET", body: [String: String]? = nil, authenticated: Bool = true
    ) async throws -> T {
        guard let basePath else { throw FbxError.notDiscovered }
        let data = try await send(
            path: basePath + path, method: method,
            body: try body.map { try JSONSerialization.data(withJSONObject: $0) },
            token: authenticated ? sessionToken : nil)
        if debug { FileHandle.standardError.write(Data("[\(method) \(path)] \(String(decoding: data, as: UTF8.self))\n".utf8)) }

        let response = try decoder.decode(FbxResponse<T>.self, from: data)
        guard response.success else {
            let code = response.errorCode ?? "unknown"
            if code == "auth_required" || code == "invalid_session" {
                sessionToken = nil
                throw FbxError.authRequired
            }
            throw FbxError.api(code: code, message: response.msg)
        }
        guard let result = response.result else { throw FbxError.emptyResult }
        return result
    }
}
