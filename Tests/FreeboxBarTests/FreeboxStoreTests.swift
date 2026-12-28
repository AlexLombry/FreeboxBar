import Foundation
import Testing
@testable import FreeboxBar

/// Fake Freebox answering in place of the network.
private final class StubBox: URLProtocol {
    enum Mode { case ok, unreachable, invalidToken, hanging }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var currentMode = Mode.ok
    nonisolated(unsafe) private static var pendingCount = 0

    static var mode: Mode {
        get { lock.withLock { currentMode } }
        set { lock.withLock { currentMode = newValue; pendingCount = 0 } }
    }
    /// Number of requests left unanswered since `mode` was last set.
    static var pending: Int { lock.withLock { pendingCount } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let path = request.url?.path ?? ""
        let mode = Self.mode
        switch mode {
        case .hanging:
            Self.lock.withLock { Self.pendingCount += 1 }
            return
        case .unreachable:
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
            return
        case .ok, .invalidToken:
            break
        }
        client?.urlProtocol(self, didReceive: URLResponse(), cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(Self.json(path: path, mode: mode).utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    private static func json(path: String, mode: Mode) -> String {
        if path.hasSuffix("api_version") {
            return #"{"api_base_url":"/api/","api_version":"16.0"}"#
        }
        if path.contains("login/session") {
            return mode == .ok
                ? #"{"success":true,"result":{"session_token":"s"}}"#
                : #"{"success":false,"error_code":"invalid_token","result":{"challenge":"c"}}"#
        }
        if path.contains("login") {
            return #"{"success":true,"result":{"challenge":"c"}}"#
        }
        if mode == .invalidToken {
            return #"{"success":false,"error_code":"auth_required"}"#
        }
        if path.contains("lan/browser") {
            return #"{"success":true,"result":[]}"#
        }
        return #"{"success":true,"result":{"state":"up","rate_down":1000}}"#
    }
}

@MainActor
@Suite(.serialized)
struct FreeboxStoreTests {
    /// Dedicated service: the real token is never read nor deleted. Every test ends with `forgetPairing()`.
    private let keychain = Keychain(service: "FreeboxBarTests")

    private func pairedStore(_ mode: StubBox.Mode) throws -> FreeboxStore {
        StubBox.mode = mode
        try keychain.save("token")
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubBox.self]
        return FreeboxStore(api: FreeboxAPI(configuration: config), keychain: keychain,
                            outageLog: OutageLog(url: .temporaryDirectory.appending(path: "\(UUID()).json")))
    }

    private func eventually(_ condition: () -> Bool) async throws -> Bool {
        for _ in 0..<300 {
            if condition() { return true }
            try await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }

    @Test func refusedTokenIsKeptAndRecovers() async throws {
        let store = try pairedStore(.ok)
        defer { store.forgetPairing() }
        #expect(try await eventually { store.phase == .connected })

        StubBox.mode = .invalidToken
        store.refreshNow()
        #expect(try await eventually { store.phase == .rejected })
        #expect(try keychain.read() == "token")
        #expect(store.connection == nil)

        StubBox.mode = .ok
        store.refreshNow()
        #expect(try await eventually { store.phase == .connected })
    }

    @Test func lostBoxMarksDataStaleThenRecovers() async throws {
        let store = try pairedStore(.ok)
        defer { store.forgetPairing() }
        #expect(try await eventually { store.phase == .connected })
        #expect(!store.isStale)

        StubBox.mode = .unreachable
        store.refreshNow()
        #expect(try await eventually { store.isStale })
        #expect(store.lastUpdate != nil)

        StubBox.mode = .ok
        store.refreshNow()
        #expect(try await eventually { !store.isStale })
    }

    @Test func forgettingDuringRefreshStaysUnpaired() async throws {
        let store = try pairedStore(.hanging)
        #expect(try await eventually { StubBox.pending > 0 })

        store.forgetPairing()
        try await Task.sleep(for: .milliseconds(300))
        #expect(store.phase == .unpaired(nil))
        #expect(try keychain.read() == nil)
    }
}
