// SPDX-License-Identifier: GPL-3.0-or-later
// Madeira Converter Exception: see LICENSE-EXCEPTION.md
// Portions copyright 2026 wamei: code taken from https://github.com/willfaust/Madeira (pull request #404)
// under GPL-3.0-or-later and modified for BCD in October 2026. See THIRD-PARTY-NOTICES.md.
// Portions copyright 2026 intraducine and David Brookes: code taken from https://github.com/willfaust/Madeira (pull request #464)
// under GPL-3.0-or-later and modified for BCD in November 2026. See THIRD-PARTY-NOTICES.md.
// Portions copyright 2026 The Porthole authors: the second fetch of a cut-short file, the failure details and the other packings
// (SteamCloudTransfer.fetch / checked / otherPackings), after https://github.com/tylerkaska112/Porthole 1.3.1 (6d4d1aa), November 2026.
//
// Steam Cloud saves for games in Madeira Dock's Steam library
// (docs/STEAM_CLOUD.md). Written from Steam's published service messages
// (Cloud.GetAppFileChangelist) and the app's `ufs` product info; the same
// model as other open-source Steam clients use.
//
// It asks Steam which save files the account has in the cloud for a game,
// finds the same files in the Wine prefix and compares them, then downloads
// and uploads what changed on one side only. A save that changed on both
// sides, or that differs with no record of an earlier sync, is left alone
// until the user chooses a side. A file a download replaces is copied to a
// backup folder first. Log tag: [steam-cloud] (App IDs, counts, save file
// names under their Steam folder names; never account data or user folder
// names).

// Modified 2026-12-03: transport only; own iPad mapping and transactions replace Wine paths.
import Foundation
import CryptoKit
import Compression

struct SteamCloudFile: Equatable, Sendable {
    /// Folder part, usually starting with a `%Root%` placeholder; may be empty.
    var prefix: String
    var name: String
    var sha: Data
    /// Unix seconds.
    var timestamp: UInt64
    var size: UInt64
    /// persist_state: 0 = present; anything else is a forgotten or deleted file.
    var persistState: UInt32

    var path: String { prefix + name }
}

struct SteamCloudListing: Equatable, Sendable {
    var changeNumber: UInt64 = 0
    var files: [SteamCloudFile] = []

    /// CCloud_GetAppFileChangelist_Response: current_change_number = 1,
    /// files = 2 { file_name = 1, sha_file = 2, time_stamp = 3, raw_file_size = 4,
    /// persist_state = 5, path_prefix_index = 7 }, path_prefixes = 4.
    static func parse(_ data: Data) throws -> SteamCloudListing {
        var decoder = ProtobufDecoder(data)
        var listing = SteamCloudListing()
        var prefixes: [String] = []
        var raw: [(file: SteamCloudFile, prefixIndex: Int?)] = []
        while let tag = try decoder.readTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): listing.changeNumber = try decoder.readVarint()
            case (4, .lengthDelimited): prefixes.append(try decoder.readString())
            case (2, .lengthDelimited):
                var sub = ProtobufDecoder(try decoder.readBytes())
                var file = SteamCloudFile(prefix: "", name: "", sha: Data(), timestamp: 0, size: 0, persistState: 0)
                var prefixIndex: Int?
                while let field = try sub.readTag() {
                    switch (field.fieldNumber, field.wireType) {
                    case (1, .lengthDelimited): file.name = try sub.readString()
                    case (2, .lengthDelimited): file.sha = try sub.readBytes()
                    case (3, .varint): file.timestamp = try sub.readVarint()
                    case (4, .varint): file.size = try sub.readVarint()
                    case (5, .varint): file.persistState = UInt32(truncatingIfNeeded: try sub.readVarint())
                    case (7, .varint): prefixIndex = Int(truncatingIfNeeded: try sub.readVarint())
                    default: try sub.skip(wireType: field.wireType)
                    }
                }
                raw.append((file, prefixIndex))
                if raw.count > 20_000 { throw SteamFileError.invalid("Steam Cloud lists more files than this app can handle.") }
            default: try decoder.skip(wireType: tag.wireType)
            }
        }
        listing.files = try raw.map { entry in
            var file = entry.file
            if let index = entry.prefixIndex {
                guard prefixes.indices.contains(index) else { throw SteamFileError.invalid("Steam returned an invalid cloud folder index.") }
                file.prefix = prefixes[index]
            }
            return file
        }
        return listing
    }
}

struct SteamCloudDownloadInfo: Sendable {
    var fileSize: UInt64 = 0      // bytes on the wire
    var rawSize: UInt64 = 0       // bytes of the file itself
    var host = ""
    var path = ""
    var https = true
    var headers: [(name: String, value: String)] = []
    var encrypted = false

    /// CCloud_ClientFileDownload_Response: file_size = 2, raw_file_size = 3,
    /// url_host = 7, url_path = 8, use_https = 9, request_headers = 10
    /// { name = 1, value = 2 }, encrypted = 11.
    static func parse(_ data: Data) throws -> SteamCloudDownloadInfo {
        var decoder = ProtobufDecoder(data)
        var info = SteamCloudDownloadInfo()
        while let tag = try decoder.readTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (2, .varint): info.fileSize = try decoder.readVarint()
            case (3, .varint): info.rawSize = try decoder.readVarint()
            case (7, .lengthDelimited): info.host = try decoder.readString()
            case (8, .lengthDelimited): info.path = try decoder.readString()
            case (9, .varint): info.https = try decoder.readVarint() != 0
            case (11, .varint): info.encrypted = try decoder.readVarint() != 0
            case (10, .lengthDelimited):
                var sub = ProtobufDecoder(try decoder.readBytes())
                var name = "", value = ""
                while let field = try sub.readTag() {
                    switch (field.fieldNumber, field.wireType) {
                    case (1, .lengthDelimited): name = try sub.readString()
                    case (2, .lengthDelimited): value = try sub.readString()
                    default: try sub.skip(wireType: field.wireType)
                    }
                }
                if !name.isEmpty, info.headers.count < 32 { info.headers.append((name, value)) }
            default: try decoder.skip(wireType: tag.wireType)
            }
        }
        return info
    }

    var url: URL? {
        guard !host.isEmpty, !host.contains("/"), !host.contains("@") else { return nil }
        // Saves and request headers always go over TLS, whatever use_https says.
        return URL(string: "https://" + host + (path.hasPrefix("/") ? path : "/" + path))
    }
}

enum SteamCloudTransfer {
    /// Saves are small; anything larger than this is refused.
    static let maxFileBytes = 16 << 20

    private static let http: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 60
        config.urlCache = nil
        return URLSession(configuration: config)
    }()

    /// The first entry of a ZIP archive (Steam sends a compressed cloud file
    /// as a one-entry archive): stored or deflated. Sizes come from the
    /// central directory, which is always filled in.
    static func unzipFirstEntry(_ data: Data, rawSize: Int) -> Data? {
        let bytes = [UInt8](data)
        func u16(_ at: Int) -> Int { Int(bytes[at]) | Int(bytes[at + 1]) << 8 }
        func u32(_ at: Int) -> Int { u16(at) | u16(at + 2) << 16 }
        guard bytes.count >= 30, u32(0) == 0x04034b50, rawSize >= 0, rawSize <= maxFileBytes else { return nil }
        let method = u16(8)
        let start = 30 + u16(26) + u16(28)
        var packed = u32(18)
        if packed == 0 {   // sizes deferred to the central directory
            var at = bytes.count - 46
            var found = false
            while at >= start {
                if u32(at) == 0x02014b50 { packed = u32(at + 20); found = true; break }
                at -= 1
            }
            guard found else { return nil }
        }
        guard start <= bytes.count, packed >= 0, start + packed <= bytes.count else { return nil }
        let payload = Array(bytes[start..<(start + packed)])
        if method == 0 { return payload.count == rawSize ? Data(payload) : nil }
        guard method == 8, rawSize > 0 else { return rawSize == 0 && method == 8 ? Data() : nil }
        let capacity = rawSize + 64
        var output = [UInt8](repeating: 0, count: capacity)
        let written = compression_decode_buffer(&output, capacity, payload, payload.count, nil, COMPRESSION_ZLIB)
        return written == rawSize ? Data(output[0..<rawSize]) : nil
    }

    /// Fetches one cloud file's bytes and checks them against the SHA-1 the
    /// cloud's own list gives. Throws rather than return anything unverified.
    static func fetch(_ info: SteamCloudDownloadInfo, expectedSHA: Data) async throws -> Data {
        guard !info.encrypted else { throw SteamFileError.invalid("This app can't read encrypted Steam Cloud files.") }
        guard let url = info.url, url.scheme == "https", url.user == nil, url.password == nil, info.fileSize <= UInt64(maxFileBytes), info.rawSize <= UInt64(maxFileBytes) else {
            throw SteamFileError.invalid("Steam didn't give a usable download link for this Steam Cloud file.")
        }
        var request = URLRequest(url: url)
        for header in info.headers { request.setValue(header.value, forHTTPHeaderField: header.name) }
        func get() async throws -> Data {
            let (bytes, response) = try await http.bytes(for: request)
            guard response.expectedContentLength <= Int64(maxFileBytes + 65536) else { throw SteamFileError.invalid("The cloud download exceeds the size limit.") }
            var body = Data()
            for try await byte in bytes { guard body.count < maxFileBytes + 65536 else { throw SteamFileError.invalid("The cloud download exceeds the size limit.") }; body.append(byte) }
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw SteamFileError.invalid("Steam Cloud returned an error (HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)).")
            }
            return body
        }
        var body = try await get()
        var outcome = checked(body, info: info, expectedSHA: expectedSHA)
        // madeira-bcd (Porthole 1.3.1, 6d4d1aa): a link that was cut short (fewer bytes than Steam said it serves) is fetched once more
        // before the file is given up on.
        if case .failure = outcome, info.fileSize > 0, body.count != Int(info.fileSize) {
            body = try await get()
            outcome = checked(body, info: info, expectedSHA: expectedSHA)
        }
        return try outcome.get()
    }

    /// madeira-bcd (Porthole 1.3.1): what arrived when a cloud file does not check out, for the log (the player sees `userText`).
    struct FetchError: LocalizedError {
        let kind: String
        let detail: String
        let userText: String
        var errorDescription: String? { userText }
    }

    /// The file's bytes, checked against Steam's SHA-1. As before: the bytes as served, or the zip's first entry when Steam says the
    /// served form differs from the file. Only when that fails (madeira-bcd, Porthole 1.3.1): the other ways Steam may have packed it
    /// (a zlib stream, gzip, bare deflate), each kept only if its SHA-1 is the one Steam listed.
    static func checked(_ body: Data, info: SteamCloudDownloadInfo, expectedSHA: Data) -> Result<Data, Error> {
        func ok(_ d: Data) -> Bool { Data(Insecure.SHA1.hash(data: d)) == expectedSHA }
        let rawSize = Int(info.rawSize)
        var unpackFailed = false
        if info.fileSize != info.rawSize || (body.count != rawSize && body.starts(with: [0x50, 0x4b, 0x03, 0x04])) {
            if let unpacked = unzipFirstEntry(body, rawSize: rawSize) {
                if ok(unpacked) { return .success(unpacked) }
            } else { unpackFailed = true }
        } else if ok(body) { return .success(body) }
        for candidate in otherPackings(body, rawSize: rawSize) {
            if let data = candidate(), ok(data) { return .success(data) }
        }
        let head = body.prefix(8).map { String(format: "%02x", $0) }.joined()
        let detail = "served=\(body.count) head=\(head.isEmpty ? "-" : head) steam-served=\(info.fileSize) raw=\(info.rawSize)"
        return .failure(unpackFailed
            ? FetchError(kind: "decompress", detail: detail, userText: "A file from Steam Cloud couldn't be decompressed.")
            : FetchError(kind: "checksum", detail: detail, userText: "A file from Steam Cloud failed its integrity check."))
    }

    /// zlib (78 xx, header and Adler-32 around a deflate stream), gzip (1f 8b 08 and its header) and bare deflate, each decoded into
    /// exactly `rawSize` bytes (at most maxFileBytes).
    private static func otherPackings(_ body: Data, rawSize: Int) -> [() -> Data?] {
        guard rawSize > 0, rawSize <= maxFileBytes, body.count >= 2 else { return [] }
        let b = [UInt8](body.prefix(10))
        var list: [() -> Data?] = []
        if b[0] & 0x0F == 8, b[0] >> 4 <= 7, (UInt16(b[0]) << 8 | UInt16(b[1])) % 31 == 0, body.count > 6 {
            list.append { inflate(body.dropFirst(2).dropLast(4), rawSize: rawSize) }
            list.append { inflate(body.dropFirst(2), rawSize: rawSize) }
        }
        if b.count >= 10, b[0] == 0x1f, b[1] == 0x8b, b[2] == 8 {
            list.append {
                let all = [UInt8](body), flags = all[3]
                var at = 10
                if flags & 4 != 0, all.count >= at + 2 { at += 2 + (Int(all[at]) | Int(all[at + 1]) << 8) }   // FEXTRA
                if flags & 8 != 0 { while at < all.count, all[at] != 0 { at += 1 }; at += 1 }             // FNAME
                if flags & 16 != 0 { while at < all.count, all[at] != 0 { at += 1 }; at += 1 }            // FCOMMENT
                if flags & 2 != 0 { at += 2 }                                                            // FHCRC
                return at < all.count ? inflate(Data(all[at...]), rawSize: rawSize) : nil
            }
        }
        list.append { inflate(body, rawSize: rawSize) }
        return list
    }

    /// A raw deflate stream (Compression's ZLIB is RFC 1951) decoded into exactly `rawSize` bytes, or nil.
    private static func inflate(_ data: Data, rawSize: Int) -> Data? {
        guard !data.isEmpty else { return nil }
        var out = Data(count: rawSize)
        let written = out.withUnsafeMutableBytes { dst -> Int in
            data.withUnsafeBytes { src -> Int in
                guard let d = dst.bindMemory(to: UInt8.self).baseAddress, let s = src.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(d, rawSize, s, data.count, nil, COMPRESSION_ZLIB)
            }
        }
        return written == rawSize ? out : nil
    }

}

struct SteamCloudUploadBlock: Sendable {
    var host = ""
    var path = ""
    var https = true
    var method: Int32 = 0
    var headers: [(name: String, value: String)] = []
    var offset: UInt64 = 0
    var length: UInt64 = 0
    var explicitBody = Data()

    /// CCloud_ClientBeginFileUpload_Response: encrypt_file = 1, block_requests = 2
    /// { url_host = 1, url_path = 2, use_https = 3, http_method = 4,
    /// request_headers = 5 { name = 1, value = 2 }, block_offset = 6,
    /// block_length = 7, explicit_body_data = 8 }.
    static func parse(_ data: Data) throws -> (encrypt: Bool, blocks: [SteamCloudUploadBlock]) {
        var decoder = ProtobufDecoder(data)
        var encrypt = false
        var blocks: [SteamCloudUploadBlock] = []
        while let tag = try decoder.readTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): encrypt = try decoder.readVarint() != 0
            case (2, .lengthDelimited):
                var sub = ProtobufDecoder(try decoder.readBytes())
                var block = SteamCloudUploadBlock()
                while let field = try sub.readTag() {
                    switch (field.fieldNumber, field.wireType) {
                    case (1, .lengthDelimited): block.host = try sub.readString()
                    case (2, .lengthDelimited): block.path = try sub.readString()
                    case (3, .varint): block.https = try sub.readVarint() != 0
                    case (4, .varint): block.method = Int32(truncatingIfNeeded: try sub.readVarint())
                    case (6, .varint): block.offset = try sub.readVarint()
                    case (7, .varint): block.length = try sub.readVarint()
                    case (8, .lengthDelimited): block.explicitBody = try sub.readBytes()
                    case (5, .lengthDelimited):
                        var header = ProtobufDecoder(try sub.readBytes())
                        var name = "", value = ""
                        while let part = try header.readTag() {
                            switch (part.fieldNumber, part.wireType) {
                            case (1, .lengthDelimited): name = try header.readString()
                            case (2, .lengthDelimited): value = try header.readString()
                            default: try header.skip(wireType: part.wireType)
                            }
                        }
                        if !name.isEmpty, block.headers.count < 32 { block.headers.append((name, value)) }
                    default: try sub.skip(wireType: field.wireType)
                    }
                }
                blocks.append(block)
                if blocks.count > 4096 { throw SteamFileError.invalid("Steam split the upload into more parts than this app allows.") }
            default: try decoder.skip(wireType: tag.wireType)
            }
        }
        return (encrypt, blocks)
    }

    var url: URL? {
        guard !host.isEmpty, !host.contains("/"), !host.contains("@") else { return nil }
        // Saves and request headers always go over TLS, whatever use_https says.
        return URL(string: "https://" + host + (path.hasPrefix("/") ? path : "/" + path))
    }
}

extension SteamCloudTransfer {
    /// madeira-bcd: the bytes of a file of `fileCount` bytes that one upload block asks for, or nil when the block lies outside the file.
    /// offset and length come from Steam: a sum past 2^64 or a length past Int.max stopped the app before; both lie outside the file.
    static func blockRange(offset: UInt64, length: UInt64, fileCount: Int) -> Range<Int>? {
        let (stop, overflow) = offset.addingReportingOverflow(length)
        guard !overflow, length <= UInt64(fileCount) else { return nil }
        let start = Int(min(offset, UInt64(fileCount)))
        let end = Int(min(stop, UInt64(fileCount)))
        guard end - start == Int(length) else { return nil }
        return start..<end
    }

    /// Sends the parts of one file where Steam asked for them. k_EHTTPMethodPOST
    /// is 3; Steam's storage otherwise takes PUT. Returns each part's HTTP status.
    @discardableResult
    static func send(_ file: Data, blocks: [SteamCloudUploadBlock]) async throws -> [Int] {
        var statuses: [Int] = []
        for block in blocks {
            guard let url = block.url, url.scheme == "https", url.user == nil, url.password == nil else { throw SteamFileError.invalid("Steam gave no usable address for an upload.") }
            var body = block.explicitBody
            if body.isEmpty {
                guard let range = blockRange(offset: block.offset, length: block.length, fileCount: file.count) else {
                    throw SteamFileError.invalid("Steam asked for a part outside the file.")
                }
                body = file.subdata(in: range)
            }
            var request = URLRequest(url: url)
            request.httpMethod = block.method == 3 ? "POST" : "PUT"
            for header in block.headers { request.setValue(header.value, forHTTPHeaderField: header.name) }
            let (_, response) = try await uploadSession.upload(for: request, from: body)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            statuses.append(status)
            guard (200..<300).contains(status) else { throw SteamFileError.invalid("Steam Cloud upload failed (HTTP \(status)).") }
        }
        return statuses
    }

    private static let uploadSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 120
        config.urlCache = nil
        return URLSession(configuration: config)
    }()
}

// MARK: - State the interface shows
