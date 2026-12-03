// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662
import Foundation
import Security

// Transport diagnostics are intentionally disabled: no response bodies, token
// fragments, account identifiers or save names go to the game's stdout logs.
enum SteamLog {
    static func trace(_ text: @autoclosure () -> String) {}
    static func event(_ text: @autoclosure () -> String) {}
}
enum SteamDevice {
    static let name = "Turing Complete iPad Cloud"
    // Valve's EOSType (SteamKit's generated SteamLanguage.cs): report iOS,
    // without inheriting the upstream macOS client identity on an iPad.
    #if canImport(UIKit)
    static let osType: Int32 = -600 // IOSUnknown (covers newer iPadOS releases)
    #else
    static let osType: Int32 = -102 // native macOS host test/transport
    #endif
}
enum SteamSignIn {
    static func credentialsForDock() -> (accountName: String, refreshToken: String)? {
        guard let tokens = TCSteamTokens.load() else { return nil }
        return (tokens.account, tokens.refresh)
    }
}
struct TCSteamTokens: Codable {
    let account: String
    let refresh: String
    let access: String
    // An independent service in this signed app's own default access group.
    // No other app's Steam sessions or credential files are inspected.
    static let service = "com.sky9662.turingcomplete.cloud.tokens.v1"
    static var query: [String: Any] { [kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: service, kSecAttrAccount as String: "cloud-account"] }
    static func load() -> TCSteamTokens? {
        var q = query; q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &found) == errSecSuccess, let raw = found as? Data,
              raw.count <= 64 * 1024 else { return nil }
        return try? JSONDecoder().decode(Self.self, from: raw)
    }
    func save() throws {
        guard !account.isEmpty, !refresh.isEmpty else { throw TCCloudError.invalid("Steam did not return a usable sign-in.") }
        let raw = try JSONEncoder().encode(self)
        guard raw.count <= 64 * 1024 else { throw TCCloudError.invalid("Steam returned an oversized sign-in record.") }
        let status = SecItemUpdate(Self.query as CFDictionary, [kSecValueData as String: raw] as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw TCCloudError.invalid("The sign-in could not be saved in this app's Keychain.") }
        var q = Self.query; q[kSecValueData as String] = raw
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(q as CFDictionary, nil) == errSecSuccess else { throw TCCloudError.invalid("The sign-in could not be saved in this app's Keychain.") }
    }
    static func clear() { SecItemDelete(query as CFDictionary) }
}
enum SteamFileError: LocalizedError {
    case invalid(String)
    var errorDescription: String? { if case .invalid(let text) = self { return text }; return nil }
}
