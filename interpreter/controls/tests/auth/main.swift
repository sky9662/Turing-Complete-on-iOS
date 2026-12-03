// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662
// Offline fixtures; no network, actual credentials or Keychain writes.
import Foundation
import Security

@MainActor func exercise() async throws {
    var checks = 0
    func check(_ value: Bool, _ message: String) { precondition(value, message); checks += 1 }
    var error: Unmanaged<CFError>?
    let attrs: [String: Any] = [kSecAttrKeyType as String: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits as String: 2048]
    let key = SecKeyCreateRandomKey(attrs as CFDictionary, &error)!
    let der = Array(SecKeyCopyExternalRepresentation(SecKeyCopyPublicKey(key)!, &error)! as Data)
    var pos = 0
    func length() -> Int {
        var n = Int(der[pos]); pos += 1
        if n & 128 != 0 { let width = n & 127; n = 0; for _ in 0..<width { n = n * 256 + Int(der[pos]); pos += 1 } }
        return n
    }
    func integer() -> Data {
        precondition(der[pos] == 2); pos += 1; let n = length()
        var data = Data(der[pos..<(pos+n)]); pos += n
        if data.first == 0 { data.removeFirst() }; return data
    }
    precondition(der[pos] == 0x30); pos += 1; _ = length()
    let modulus = integer(), exponent = integer()
    var rsa = ProtobufEncoder(); rsa.writeString(fieldNumber: 1, value: modulus.hexString)
    rsa.writeString(fieldNumber: 2, value: exponent.hexString); rsa.writeUInt64(fieldNumber: 3, value: 77)
    var types: [UInt32] = [4, 3], calls = 0, submits = 0, wrongCode = true
    let auth = SteamCredentialAuth(transport: { method, body, http in
        calls += 1
        switch method {
        case "GetPasswordRSAPublicKey": check(http == "GET", "RSA GET"); return rsa.data
        case "BeginAuthSessionViaCredentials":
            check(http == "POST", "credentials POST")
            var decoder = ProtobufDecoder(body), strings: [UInt32: String] = [:]
            while let tag = try decoder.readTag() {
                if tag.wireType == .lengthDelimited {
                    let value = try decoder.readBytes()
                    if tag.fieldNumber != 9 { strings[tag.fieldNumber] = String(data: value, encoding: .utf8) }
                } else { try decoder.skip(wireType: tag.wireType) }
            }
            check(strings[2] == "fixture-account" && strings[1] == SteamDevice.name, "Valve credential field numbers")
            let encrypted = Data(base64Encoded: strings[3]!)!
            let plaintext = SecKeyCreateDecryptedData(key, .rsaEncryptionPKCS1, encrypted as CFData, &error)! as Data
            check(plaintext == Data("offline-password".utf8), "real RSA password encryption")
            check(body.range(of: Data("offline-password".utf8)) == nil, "no plaintext password in request")
            var reply = ProtobufEncoder(); reply.writeUInt64(fieldNumber: 1, value: 123)
            reply.writeBytes(fieldNumber: 2, value: Data([1,2,3])); reply.writeFixed64(fieldNumber: 5, value: 456)
            for type in types { var option = ProtobufEncoder(); option.writeUInt32(fieldNumber: 1, value: type); reply.writeBytes(fieldNumber: 4, value: option.data) }
            return reply.data
        case "UpdateAuthSessionWithSteamGuardCode":
            submits += 1
            var decoder = ProtobufDecoder(body), validID = false, validCode = false
            while let tag = try decoder.readTag() {
                if tag.fieldNumber == 2 {
                    check(tag.wireType == .fixed64, "SteamID fixed64")
                    validID = try decoder.readFixed64() == 456
                } else if tag.fieldNumber == 3 { validCode = try decoder.readString() == "ABCDE" }
                else { try decoder.skip(wireType: tag.wireType) }
            }
            check(validID && validCode, "Guard session and normalized code")
            if wrongCode { wrongCode = false; throw SteamError.authenticationFailed("fixture rejected code") }; return Data()
        case "PollAuthSessionStatus":
            var reply = ProtobufEncoder(); reply.writeString(fieldNumber: 3, value: "offline-refresh")
            reply.writeString(fieldNumber: 4, value: "offline-access"); return reply.data
        default: preconditionFailure("unexpected request")
        }
    })
    let prompt = try await auth.begin(username: " fixture-account ", password: "offline-password")
    check(prompt?.codeType == .device && prompt?.canApprove == true, "approval first still offers code")
    do { try await auth.submitSteamGuardCode("abcde", type: .device); preconditionFailure("bad code accepted") } catch { checks += 1 }
    try await auth.submitSteamGuardCode(" abcde ", type: .device)
    check(submits == 2, "retry same Guard session")
    let tokens = try await auth.pollForTokens()
    check(tokens.accountName == "fixture-account" && tokens.refreshToken == "offline-refresh", "token account fallback")
    types = [1]; let plain = try await auth.begin(username: "fixture-account", password: "offline-password")
    check(plain == nil, "no Guard required")
    types = [5]; let approval = try await auth.begin(username: "fixture-account", password: "offline-password")
    check(approval?.codeType == nil && approval?.canApprove == true, "approval-only supported")
    types = [99]
    do { _ = try await auth.begin(username: "fixture-account", password: "offline-password"); preconditionFailure("unknown Guard accepted") } catch { checks += 1 }
    auth.reset(); let previous = calls
    do { _ = try await auth.pollForTokens(); preconditionFailure("reset session polled") } catch { checks += 1 }
    do { _ = try await auth.begin(username: "", password: ""); preconditionFailure("empty account accepted") } catch { checks += 1 }
    let cancelled = Task { @MainActor in
        withUnsafeCurrentTask { $0?.cancel() }
        return try await auth.begin(username: "fixture-account", password: "offline-password")
    }
    do { _ = try await cancelled.value; preconditionFailure("cancel ignored") } catch is CancellationError { checks += 1 }
    check(calls == previous, "invalid/reset/cancelled calls never reach transport")
    print("Steam credentials: \(checks) offline RSA, Guard, retry and cancellation checks PASS; no network or Keychain writes")
}
try await exercise()
