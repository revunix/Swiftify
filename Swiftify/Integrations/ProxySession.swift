//
//  ProxySession.swift
//  Swiftify
//
//  The URLSession factory that carries the proxy choice, and the one session the app's
//  integration layer shares.
//

import CFNetwork
import Foundation
import Observation

/// Holds the chosen proxy settings and the URLSession built from them. Existing network calls
/// are unchanged; callers that want the user's proxy ask for `ProxySession.shared.current` or
/// build their own with `ProxySession.makeSession(for:)`.
@MainActor
@Observable
final class ProxySession {
    static let shared = ProxySession()

    private(set) var settings: ProxySettings
    private(set) var current: URLSession

    private init(defaults: UserDefaults = .standard) {
        let loaded = ProxySettings.load(defaults: defaults)
        settings = loaded
        current = Self.makeSession(for: loaded)
    }

    /// A fresh session for `settings`, whether or not it is the stored one.
    nonisolated static func makeSession(for settings: ProxySettings) -> URLSession {
        let configuration = URLSessionConfiguration.default
        if let dictionary = connectionProxyDictionary(for: settings) {
            configuration.connectionProxyDictionary = dictionary
        }
        let delegate = ProxyCredentialDelegate(settings: settings)
        return URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
    }

    /// The session for the active proxy from non-isolated async callers.
    nonisolated static func currentSession() async -> URLSession {
        await MainActor.run { shared.current }
    }

    /// A fresh session for the currently applied settings.
    func makeSession() -> URLSession {
        Self.makeSession(for: settings)
    }

    /// Validates, stores and applies `newSettings`, replacing `current` with a new session.
    func apply(_ newSettings: ProxySettings) throws {
        if let error = newSettings.validationError() {
            throw error
        }
        try newSettings.save()
        settings = newSettings
        current = Self.makeSession(for: newSettings)
    }

    /// The `connectionProxyDictionary` for URLSession. Nil for `.system`, leaving URLSession's
    /// default of using the system's proxy settings.
    nonisolated static func connectionProxyDictionary(for settings: ProxySettings) -> [AnyHashable: Any]? {
        switch settings.mode {
        case .system:
            return nil
        case .none:
            return disabledProxyDictionary
        case .http:
            var dictionary = disabledProxyDictionary
            let host = settings.trimmedHost
            dictionary[kCFNetworkProxiesHTTPEnable as AnyHashable] = 1
            dictionary[kCFNetworkProxiesHTTPProxy as AnyHashable] = host
            dictionary[kCFNetworkProxiesHTTPPort as AnyHashable] = settings.port
            dictionary[kCFNetworkProxiesHTTPSEnable as AnyHashable] = 1
            dictionary[kCFNetworkProxiesHTTPSProxy as AnyHashable] = host
            dictionary[kCFNetworkProxiesHTTPSPort as AnyHashable] = settings.port
            addCredentials(from: settings, to: &dictionary)
            return dictionary
        case .socks5:
            var dictionary = disabledProxyDictionary
            dictionary[kCFNetworkProxiesSOCKSEnable as AnyHashable] = 1
            dictionary[kCFNetworkProxiesSOCKSProxy as AnyHashable] = settings.trimmedHost
            dictionary[kCFNetworkProxiesSOCKSPort as AnyHashable] = settings.port
            addCredentials(from: settings, to: &dictionary)
            return dictionary
        }
    }

    /// Every kind off, so a manual or explicit-off choice does not inherit a system proxy.
    private nonisolated static var disabledProxyDictionary: [AnyHashable: Any] {
        [
            kCFNetworkProxiesHTTPEnable as AnyHashable: 0,
            kCFNetworkProxiesHTTPSEnable as AnyHashable: 0,
            kCFNetworkProxiesSOCKSEnable as AnyHashable: 0,
            kCFNetworkProxiesProxyAutoConfigEnable as AnyHashable: 0,
            kCFNetworkProxiesProxyAutoDiscoveryEnable as AnyHashable: 0,
        ]
    }

    private nonisolated static func addCredentials(from settings: ProxySettings, to dictionary: inout [AnyHashable: Any]) {
        guard !settings.username.isEmpty || !settings.password.isEmpty else { return }
        dictionary[kCFProxyUsernameKey as AnyHashable] = settings.username
        dictionary[kCFProxyPasswordKey as AnyHashable] = settings.password
    }
}

/// Answers a proxy's authentication challenge with the configured login. Only proxy challenges
/// are answered; a server's challenge left to the request itself.
private final class ProxyCredentialDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let username: String
    private let password: String

    init(settings: ProxySettings) {
        username = settings.mode.needsServer ? settings.username : ""
        password = settings.mode.needsServer ? settings.password : ""
    }

    private var hasCredentials: Bool {
        !username.isEmpty || !password.isEmpty
    }

    func urlSession(
        _: URLSession,
        task _: URLSessionTask,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void,
    ) {
        guard hasCredentials, challenge.protectionSpace.proxyType != nil else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        let credential = URLCredential(user: username, password: password, persistence: .forSession)
        completionHandler(.useCredential, credential)
    }
}
