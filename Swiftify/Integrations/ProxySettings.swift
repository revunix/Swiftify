//
//  ProxySettings.swift
//  Swiftify
//
//  The proxy settings for sessions made through `ProxySession`, and the Keychain-backed storage
//  for its login.
//

import Foundation
import Security
import SwiftUI

/// Where a session goes to reach the network.
nonisolated enum ProxyMode: String, Codable, CaseIterable, Identifiable, Sendable {
    /// The proxy the system or environment has configured, as URLSession uses by default.
    case system
    /// A direct connection, even where the system has a proxy.
    case none
    case http
    case socks5

    var id: String { rawValue }

    /// Whether a server has to be named, and so whether host, port and login apply.
    var needsServer: Bool {
        self == .http || self == .socks5
    }

    var title: LocalizedStringKey {
        switch self {
        case .system: "integration.proxy.mode.system"
        case .none: "integration.proxy.mode.none"
        case .http: "integration.proxy.mode.http"
        case .socks5: "integration.proxy.mode.socks5"
        }
    }
}

/// What is wrong with a manual proxy's address.
nonisolated enum ProxyValidationError: Error, Equatable, LocalizedError, Sendable {
    case missingHost
    case invalidHost
    case invalidPort

    var errorDescription: String? {
        switch self {
        case .missingHost, .invalidHost:
            String(localized: "integration.proxy.error.host")
        case .invalidPort:
            String(localized: "integration.proxy.error.port")
        }
    }
}

/// A failed write of the proxy's password to the Keychain.
nonisolated enum ProxyStorageError: Error, Equatable, LocalizedError, Sendable {
    case keychain(OSStatus)

    var errorDescription: String? {
        switch self {
        case let .keychain(status):
            "Keychain error \(status)"
        }
    }
}

/// The user's proxy choice. The password is deliberately not part of the encoded form: it lives
/// in the Keychain, and a JSON copy in UserDefaults would be a plain-text credential.
nonisolated struct ProxySettings: Codable, Equatable, Sendable {
    var mode: ProxyMode
    var host: String
    var port: Int
    var username: String
    var password: String

    init(
        mode: ProxyMode = .system,
        host: String = "",
        port: Int = 8080,
        username: String = "",
        password: String = "",
    ) {
        self.mode = mode
        self.host = host
        self.port = port
        self.username = username
        self.password = password
    }

    private enum CodingKeys: String, CodingKey {
        case mode, host, port, username
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        mode = try container.decodeIfPresent(ProxyMode.self, forKey: .mode) ?? .system
        host = try container.decodeIfPresent(String.self, forKey: .host) ?? ""
        port = try container.decodeIfPresent(Int.self, forKey: .port) ?? 8080
        username = try container.decodeIfPresent(String.self, forKey: .username) ?? ""
        // Never read from the encoded copy; `load()` brings it over from the Keychain.
        password = ""
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(mode, forKey: .mode)
        try container.encode(host, forKey: .host)
        try container.encode(port, forKey: .port)
        try container.encode(username, forKey: .username)
    }

    var trimmedHost: String {
        host.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Nil when the settings can be used, and what has to be fixed otherwise.
    func validationError() -> ProxyValidationError? {
        guard mode.needsServer else { return nil }
        let host = trimmedHost
        guard !host.isEmpty else { return .missingHost }
        guard Self.isValidHost(host) else { return .invalidHost }
        guard (1 ... 65535).contains(port) else { return .invalidPort }
        return nil
    }

    /// A hostname, IPv4 address or bracketed IPv6 address: letters, digits and the punctuation a
    /// host may carry, without a scheme, a path or an embedded port.
    static func isValidHost(_ raw: String) -> Bool {
        let host = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty, host.count <= 253 else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-_[]:"))
        return host.unicodeScalars.allSatisfy(allowed.contains)
    }

    // MARK: - Storage

    static let defaultsKey = "proxySettings"
    private static let keychainService = "rvdh.Swiftify.proxy"
    private static let keychainAccount = "password"

    /// The stored settings, with the password read back from the Keychain.
    static func load(defaults: UserDefaults = .standard) -> ProxySettings {
        guard let data = defaults.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode(ProxySettings.self, from: data)
        else {
            return ProxySettings()
        }
        var settings = decoded
        settings.password = loadPassword() ?? ""
        return settings
    }

    /// Writes the address and login to UserDefaults, and the password to the Keychain.
    func save(defaults: UserDefaults = .standard) throws {
        let data = try JSONEncoder().encode(self)
        try Self.savePassword(password)
        defaults.set(data, forKey: Self.defaultsKey)
    }

    private static func baseKeychainQuery() -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
        ]
    }

    private static func loadPassword() -> String? {
        var query = baseKeychainQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data
        else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    private static func savePassword(_ password: String) throws {
        let query = baseKeychainQuery()
        SecItemDelete(query as CFDictionary)
        guard !password.isEmpty else { return }
        var attributes = query
        attributes[kSecValueData as String] = Data(password.utf8)
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else { throw ProxyStorageError.keychain(status) }
    }
}
