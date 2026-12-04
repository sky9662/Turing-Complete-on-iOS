// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright 2026 sky9662. Madeira Converter Exception: LICENSE-EXCEPTION.md.
import Foundation
import CommonCrypto

enum SteamChunkDecoder {
    /// A compressed container is never accepted solely on a successful decode.
    /// Both the manifest's SHA-1 and its zero-seeded Adler-32 are mandatory.
    static func decodeDecrypted(_ input: Data, expectedSize: Int,
                                sha1: Data, adler: UInt32) throws -> Data {
        guard expectedSize > 0, expectedSize <= Int(DepotManifest.maximumChunkBytes),
              !input.isEmpty, input.count <= Int(DepotManifest.maximumChunkBytes)+4096,
              sha1.count == Int(CC_SHA1_DIGEST_LENGTH) else { throw SteamError.decompressionFailed }
        var output=Data(count:expectedSize)
        let rc=input.withUnsafeBytes { source in
            output.withUnsafeMutableBytes { destination in
                TCSteamChunkDecode(source.bindMemory(to:UInt8.self).baseAddress, input.count,
                                   destination.bindMemory(to:UInt8.self).baseAddress, expectedSize)
            }
        }
        guard rc == 0 else { throw SteamError.decompressionFailed }
        return try verifyPlaintext(output,expectedSize:expectedSize,sha1:sha1,adler:adler)
    }
    static func verifyPlaintext(_ output:Data,expectedSize:Int,sha1:Data,adler:UInt32) throws -> Data {
        guard expectedSize>0,expectedSize<=Int(DepotManifest.maximumChunkBytes),output.count==expectedSize,
              sha1.count==Int(CC_SHA1_DIGEST_LENGTH) else { throw SteamError.decompressionFailed }
        var digest=[UInt8](repeating:0,count:Int(CC_SHA1_DIGEST_LENGTH))
        let checksum=output.withUnsafeBytes { bytes -> UInt32 in
            CC_SHA1(bytes.baseAddress, CC_LONG(expectedSize), &digest)
            return TCSteamChunkAdler(bytes.bindMemory(to:UInt8.self).baseAddress, expectedSize)
        }
        guard Data(digest) == sha1, checksum == adler else { throw SteamError.checksumMismatch }
        return output
    }

    static func process(_ encrypted: Data, depotKey: Data,
                        chunk: DepotManifest.ChunkEntry) throws -> Data {
        guard encrypted.count == Int(chunk.compressedSize) else { throw SteamError.decompressionFailed }
        return try decodeDecrypted(SteamContentCipher.decrypt(encrypted,depotKey:depotKey),
                                   expectedSize:Int(chunk.uncompressedSize),sha1:chunk.sha,adler:chunk.crc)
    }
}
