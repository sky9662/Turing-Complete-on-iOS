// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright 2026 Jfishin, 125hz
// Madeira Converter Exception: see LICENSE-EXCEPTION.md
// Portions copyright 2026 intraducine and David Brookes, from Madeira PR #464.
// Adapted from BCD Content/ContentDecryptor.swift, revision
// 8c784fe01359ece82158567676948628f5f41099.
// Modifications copyright 2026 sky9662.
// Modified 2026-12-04: bounded, standalone depot AES decoding; no filesystem,
// network, credential persistence, compression fallback or transport logging.
import Foundation
import CommonCrypto

enum SteamContentCipher {
    static let maximumCiphertextBytes = 64 * 1024 * 1024 + 32

    /// Steam encrypts the IV with AES-256-ECB, then uses that IV for the
    /// AES-256-CBC/PKCS7 payload. The key must come from an authorized CM session.
    static func decrypt(_ encrypted: Data, depotKey: Data) throws -> Data {
        guard depotKey.count == 32 else {
            throw SteamError.decryptionFailed("The depot key has an invalid length.")
        }
        guard encrypted.count >= 32, encrypted.count <= maximumCiphertextBytes,
              (encrypted.count - 16) % 16 == 0 else {
            throw SteamError.decryptionFailed("The encrypted payload is incomplete or too large.")
        }
        var iv = Data(count: 16)
        var ivLength = 0
        let ivStatus = depotKey.withUnsafeBytes { key in
            encrypted.prefix(16).withUnsafeBytes { input in
                iv.withUnsafeMutableBytes { output in
                    CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES),
                            CCOptions(kCCOptionECBMode), key.baseAddress!, 32, nil,
                            input.baseAddress!, 16, output.baseAddress!, 16, &ivLength)
                }
            }
        }
        guard ivStatus == kCCSuccess, ivLength == 16 else {
            throw SteamError.decryptionFailed("The payload IV could not be decoded.")
        }
        let body = encrypted.dropFirst(16)
        var output = Data(count: body.count)
        var length = 0
        let status = depotKey.withUnsafeBytes { key in
            iv.withUnsafeBytes { vector in
                body.withUnsafeBytes { input in
                    output.withUnsafeMutableBytes { destination in
                        CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES),
                                CCOptions(0), key.baseAddress!, 32,
                                vector.baseAddress!, input.baseAddress!, body.count,
                                destination.baseAddress!, body.count, &length)
                    }
                }
            }
        }
        guard status == kCCSuccess, length == body.count else {
            throw SteamError.decryptionFailed("Steam's encrypted payload could not be decoded.")
        }
        // Validate every PKCS7 byte ourselves. Depot encryption is not
        // authenticated: successful AES/padding alone never proves integrity;
        // callers must still verify manifest chunk/file hashes before use.
        guard let last = output.last, last >= 1, last <= 16,
              output.suffix(Int(last)).allSatisfy({ $0 == last }) else {
            throw SteamError.decryptionFailed("The encrypted payload has invalid padding.")
        }
        output.removeLast(Int(last))
        return output
    }

    static func filename(_ value: String, encrypted: Bool, depotKey: Data?) throws -> String {
        guard value.utf8.count <= 8192 else {
            throw SteamError.manifestFetchFailed("A filename is too long.")
        }
        guard encrypted else { return value }
        guard let depotKey, depotKey.count == 32,
              let cipher = Data(base64Encoded: value.filter { !$0.isWhitespace }) else {
            throw SteamError.manifestFetchFailed("The encrypted file list needs a valid depot key.")
        }
        var decoded = try decrypt(cipher, depotKey: depotKey)
        while decoded.last == 0 { decoded.removeLast() }
        guard let name = String(data: decoded, encoding: .utf8), !name.isEmpty else {
            throw SteamError.manifestFetchFailed("An encrypted filename could not be decoded.")
        }
        return name
    }
}
