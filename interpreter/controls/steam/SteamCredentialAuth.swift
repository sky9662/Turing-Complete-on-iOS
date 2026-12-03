// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright 2026 Jfishin, 125hz
// Madeira Converter Exception: see LICENSE-EXCEPTION.md
//
// Derived from Jfishin's Madeira Steam client, used in Madeira with the
// author's permission (see docs/STEAM_SIGNIN.md, "Provenance").

// Modified 2026-12-03: fixed-game iOS adapter, bounded replies/polling, injectable offline transport.
import Foundation
import Security

/// What Steam Guard asks for after the password is accepted.
struct SteamGuardPrompt: Equatable {
    /// A code can be typed: from the Steam mobile app (.device) or email (.email).
    var codeType: SteamGuardType?
    /// The sign-in can also be approved directly in the Steam mobile app or
    /// from a link in email; polling picks that up without a code.
    var canApprove: Bool
    /// Steam's hint for email codes (for example the address domain).
    var hint: String
}

/// Handles account name + password + Steam Guard authentication via the
/// Steam HTTPS Web API. The refresh token it returns is what Valve's own
/// client accepts for a later sign-in (see SteamSignIn.credentialsForDock()).
///
/// Madeira: the flow is split into begin / submit code / poll so the
/// interface can offer a code field and in-app approval at the same time.
/// The original port only looked at the first allowed confirmation, which
/// hid the code option whenever Steam listed app approval first. The password
/// is encrypted with Steam's RSA key before it leaves the device and is not
/// stored.
@MainActor
class SteamCredentialAuth {

    typealias Transport = (String, Data, String) async throws -> Data
    private let transport: Transport?
    init(transport: Transport? = nil) { self.transport = transport }
    private func request(_ method: String, body: Data, httpMethod: String = "POST") async throws -> Data {
        try Task.checkCancellation()
        let data: Data
        if let transport { data = try await transport(method, body, httpMethod) }
        else { data = try await SteamAuthAPI.call(method, body: body, httpMethod: httpMethod) }
        try Task.checkCancellation()
        guard data.count <= 64 * 1024 else { throw SteamError.invalidMessage }
        return data
    }
    func reset() { clientID = 0; requestIDData = Data(); steamID = 0; accountName = "" }
    // Auth session state
    private var clientID: UInt64 = 0
    private var requestIDData: Data = Data()
    private var pollInterval: Double = 5.0
    private var steamID: UInt64 = 0
    private(set) var accountName = ""

    // MARK: - Public API

    /// Start a password sign-in. Returns nil when Steam needs no further
    /// confirmation; otherwise the Steam Guard options to present. In both
    /// cases call `pollForTokens()` next.
    func begin(username: String, password: String) async throws -> SteamGuardPrompt? {
        reset()
        let username = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !username.isEmpty, username.utf8.count <= 256, !password.isEmpty, password.utf8.count <= 1024 else {
            throw SteamError.invalidCredentials
        }
        accountName = username

        // Step 1: Get RSA public key for password encryption
        var rsaRequest = CAuthentication_GetPasswordRSAPublicKey_Request()
        rsaRequest.accountName = username

        // GetPasswordRSAPublicKey is the one IAuthenticationService method that requires GET.
        let rsaData = try await request("GetPasswordRSAPublicKey", body: rsaRequest.serialize(), httpMethod: "GET")
        let rsaResponse = try CAuthentication_GetPasswordRSAPublicKey_Response.deserialize(from: rsaData)

        guard (256...1024).contains(rsaResponse.publicKeyMod.utf8.count),
              !rsaResponse.publicKeyExp.isEmpty, rsaResponse.publicKeyExp.utf8.count <= 16 else {
            throw SteamError.invalidCredentials
        }

        // Step 2: Encrypt password with Steam's RSA public key
        let encryptedPassword = try encryptPassword(
            password: password,
            modulus: rsaResponse.publicKeyMod,
            exponent: rsaResponse.publicKeyExp
        )

        // Step 3: Begin auth session
        var beginRequest = CAuthentication_BeginAuthSessionViaCredentials_Request()
        beginRequest.accountName = username
        beginRequest.encryptedPassword = encryptedPassword
        beginRequest.encryptionTimestamp = rsaResponse.timestamp
        beginRequest.deviceFriendlyName = SteamDevice.name
        beginRequest.platformType = 1  // k_EAuthTokenPlatformType_SteamClient: a token the Steam client can use
        beginRequest.persistence = 1   // Persistent session

        let beginData = try await request("BeginAuthSessionViaCredentials", body: beginRequest.serialize())
        let beginResponse = try CAuthentication_BeginAuthSessionViaCredentials_Response.deserialize(from: beginData)
        guard beginResponse.clientID != 0, beginResponse.steamid != 0,
              !beginResponse.requestID.isEmpty, beginResponse.requestID.count <= 4096 else { throw SteamError.invalidCredentials }

        clientID = beginResponse.clientID
        steamID = beginResponse.steamid
        requestIDData = beginResponse.requestID
        pollInterval = beginResponse.interval.isFinite ? min(max(Double(beginResponse.interval), 1), 30) : 5

        // Step 4: Steam Guard. k_EAuthSessionGuardType: 1 none, 2 email code,
        // 3 device code, 4 device confirmation, 5 email confirmation.
        let types = Set(beginResponse.allowedConfirmations.map(\.confirmationType))
        if types.isEmpty || types == [1] { return nil }
        let codeType: SteamGuardType? = types.contains(3) ? .device : (types.contains(2) ? .email : nil)
        let hint = beginResponse.allowedConfirmations.first(where: { $0.confirmationType == 2 }).map(\.associatedMessage) ?? ""
        let canApprove = types.contains(4) || types.contains(5)
        guard codeType != nil || canApprove else {
            throw SteamError.authenticationFailed("This account needs a Steam verification method this version does not support.")
        }
        return SteamGuardPrompt(codeType: codeType, canApprove: canApprove, hint: String(hint.prefix(128)))
    }

    /// Submit a Steam Guard code. Polling (already running or started next)
    /// then receives the tokens.
    func submitSteamGuardCode(_ code: String, type: SteamGuardType) async throws {
        let code = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard clientID != 0, steamID != 0, code.count == 5, code.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) }) else {
            throw SteamError.authenticationFailed("Enter the five-character Steam Guard code.")
        }
        var updateRequest = CAuthentication_UpdateAuthSessionWithSteamGuardCode_Request()
        updateRequest.clientID = clientID
        updateRequest.steamid = steamID
        updateRequest.code = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        updateRequest.codeType = type == .email ? 2 : 3

        _ = try await request("UpdateAuthSessionWithSteamGuardCode", body: updateRequest.serialize())
    }

    /// Poll until Steam issues tokens (after a code, an in-app approval, or
    /// immediately when no confirmation is needed). Cancel the task to stop.
    func pollForTokens() async throws -> (refreshToken: String, accessToken: String, accountName: String) {
        guard clientID != 0, !requestIDData.isEmpty else { throw SteamError.authSessionExpired }
        let deadline = ProcessInfo.processInfo.systemUptime + 5 * 60
        while ProcessInfo.processInfo.systemUptime < deadline {
            try Task.checkCancellation()
            var pollRequest = CAuthentication_PollAuthSessionStatus_Request()
            pollRequest.clientID = clientID
            pollRequest.requestID = requestIDData

            // build 666 (issue #39): a lost connection (the Steam app in front for the approval) waits and asks again
            let responseData: Data
            if transport != nil {
                responseData = try await request("PollAuthSessionStatus", body: pollRequest.serialize())
            } else {
                responseData = try await SteamAuthAPI.pollCall("PollAuthSessionStatus", body: pollRequest.serialize(),
                                                              interval: pollInterval, flow: "password")
            }
            try Task.checkCancellation()
            guard responseData.count <= 64 * 1024 else { throw SteamError.invalidMessage }
            let pollResponse = try CAuthentication_PollAuthSessionStatus_Response.deserialize(from: responseData)

            if pollResponse.newClientID != 0 {
                clientID = pollResponse.newClientID
            }

            if !pollResponse.refreshToken.isEmpty && !pollResponse.accessToken.isEmpty {
                let name = pollResponse.accountName.isEmpty ? accountName : pollResponse.accountName
                return (refreshToken: pollResponse.refreshToken, accessToken: pollResponse.accessToken, accountName: name)
            }

            try await Task.sleep(nanoseconds: UInt64(max(1, pollInterval) * 1_000_000_000))
        }
        throw SteamError.authSessionExpired
    }

    // MARK: - RSA Password Encryption

    private func encryptPassword(password: String, modulus: String, exponent: String) throws -> String {
        guard let modulusData = Data(hexString: modulus),
              let exponentData = Data(hexString: exponent) else {
            throw SteamError.rsaKeyFetchFailed
        }

        let passwordData = Data(password.utf8)
        let keyData = buildRSAPublicKeyDER(modulus: modulusData, exponent: exponentData)

        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass as String: kSecAttrKeyClassPublic,
            kSecAttrKeySizeInBits as String: modulusData.count * 8,
        ]

        var error: Unmanaged<CFError>?
        guard let publicKey = SecKeyCreateWithData(keyData as CFData, attributes as CFDictionary, &error) else {
            throw SteamError.rsaKeyFetchFailed
        }

        guard let encrypted = SecKeyCreateEncryptedData(publicKey, .rsaEncryptionPKCS1, passwordData as CFData, &error) else {
            throw SteamError.rsaKeyFetchFailed
        }

        return (encrypted as Data).base64EncodedString()
    }

    private func buildRSAPublicKeyDER(modulus: Data, exponent: Data) -> Data {
        func lengthField(_ length: Int) -> Data {
            if length < 128 {
                return Data([UInt8(length)])
            } else if length < 256 {
                return Data([0x81, UInt8(length)])
            } else {
                return Data([0x82, UInt8(length >> 8), UInt8(length & 0xFF)])
            }
        }

        func integerField(_ data: Data) -> Data {
            var bytes = Data([0x02])
            var payload = data
            if let first = payload.first, first & 0x80 != 0 {
                payload.insert(0x00, at: 0)
            }
            bytes.append(contentsOf: lengthField(payload.count))
            bytes.append(payload)
            return bytes
        }

        let modulusField = integerField(modulus)
        let exponentField = integerField(exponent)

        var rsaKeyBody = Data([0x30])
        let bodyLen = modulusField.count + exponentField.count
        rsaKeyBody.append(contentsOf: lengthField(bodyLen))
        rsaKeyBody.append(modulusField)
        rsaKeyBody.append(exponentField)

        return rsaKeyBody
    }
}

// MARK: - Data Hex Extension

extension Data {
    init?(hexString: String) {
        let hex = hexString.lowercased()
        guard hex.count % 2 == 0 else { return nil }

        var data = Data(capacity: hex.count / 2)
        var index = hex.startIndex
        while index < hex.endIndex {
            let nextIndex = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<nextIndex], radix: 16) else { return nil }
            data.append(byte)
            index = nextIndex
        }
        self = data
    }

    var hexString: String {
        map { String(format: "%02x", $0) }.joined()
    }
}

