// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright 2026 Jfishin, 125hz
// Madeira Converter Exception: see LICENSE-EXCEPTION.md
// Portions copyright 2026 NevesHenry and intraducine, from Madeira PR #604.
// Adapted from BCD Content/DepotManifest.swift, revision
// 8c784fe01359ece82158567676948628f5f41099.
// Modifications copyright 2026 sky9662.
// Modified 2026-12-04: strict framed identity/metadata, SHA-1 and symlink fields,
// bounded arithmetic and Mac case preservation; no filesystem or network calls.
// Wire fields: SteamTracking/Protobufs steam/content_manifest.proto.
// Frame markers: SteamRE/SteamKit SteamKit2/SteamKit2/Types/DepotManifest.cs.
import Foundation

struct DepotManifest {
    static let customExecutableFlag: UInt32 = 0x80
    static let maximumBytes = 64 * 1024 * 1024
    static let maximumFiles = 100_000
    static let maximumChunks = 2_000_000
    static let maximumChunkBytes: UInt32 = 64 * 1024 * 1024
    static let maximumFileBytes: UInt64 = 64 * 1024 * 1024 * 1024
    static let maximumTotalBytes: UInt64 = 256 * 1024 * 1024 * 1024

    let depotID: UInt32
    let manifestGID: UInt64
    let creationTime: UInt32
    let filenamesWereEncrypted: Bool
    let reportedUncompressedSize: UInt64
    let reportedCompressedSize: UInt64
    let totalUncompressedSize: UInt64
    let totalCompressedSize: UInt64
    let files: [FileEntry]
    // Preserved for the content protocol; parsing is not signature verification.
    let signature: Data

    struct FileEntry {
        let filename: String
        let size: UInt64
        let flags: UInt32
        let filenameSHA1: Data
        let contentSHA1: Data
        let chunks: [ChunkEntry]
        let linkTarget: String?
        var isSymlink: Bool { flags & 0x200 != 0 }
        var isDirectory: Bool { flags & 0x40 != 0 && !isSymlink }
        var isExecutable: Bool { flags & 0x20 != 0 }
        var requiresClientCustomization: Bool { flags & DepotManifest.customExecutableFlag != 0 }
    }
    struct ChunkEntry {
        let sha: Data
        let crc: UInt32
        let offset: UInt64
        let compressedSize: UInt32
        let uncompressedSize: UInt32
        var shaHex: String { sha.map { String(format: "%02x", $0) }.joined() }
    }
    private struct Metadata {
        var depot: UInt32 = 0
        var gid: UInt64 = 0
        var created: UInt32 = 0
        var encrypted = false
        var disk: UInt64 = 0
        var compressed: UInt64 = 0
    }
    private static func invalid(_ message: String) -> SteamError { .manifestFetchFailed(message) }
    private static func wire(_ actual: ProtoWireType, _ expected: ProtoWireType) throws {
        guard actual == expected else { throw invalid("A file-list field has the wrong type.") }
    }
    private static func uint32(_ value: UInt64) throws -> UInt32 {
        guard let value = UInt32(exactly: value) else { throw invalid("A file-list number is out of range.") }
        return value
    }
    private static func single(_ field: UInt32, _ seen: inout Set<UInt32>) throws {
        guard seen.insert(field).inserted else { throw invalid("A file-list field is repeated unexpectedly.") }
    }

    /// Only the modern Steam envelope is accepted. Identity comes from its
    /// metadata and must match the depot and version selected through the CM.
    static func parse(depotID: UInt32, manifestGID: UInt64, data source: Data,
                      depotKey: Data? = nil) throws -> DepotManifest {
        let data = source.startIndex == 0 ? source : source.withUnsafeBytes { Data($0) }
        guard depotID != 0, manifestGID != 0, data.count >= 4, data.count <= maximumBytes else {
            throw invalid("The file list is missing or exceeds its size limit.")
        }
        let payloadMagic: UInt32 = 0x71f617d0, metadataMagic: UInt32 = 0x1f4812be
        let signatureMagic: UInt32 = 0x1b81b817, endMagic: UInt32 = 0x32c415ab
        var cursor = 0, frames: [UInt32: Data] = [:]
        var ended = false
        func word(_ offset: Int) -> UInt32 {
            data.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self)) }
        }
        while cursor < data.count {
            guard data.count - cursor >= 4 else { throw invalid("A file-list marker is truncated.") }
            let magic = word(cursor); cursor += 4
            if magic == endMagic {
                guard cursor == data.count else { throw invalid("The file list has trailing data.") }
                ended = true; break
            }
            guard [payloadMagic, metadataMagic, signatureMagic].contains(magic), frames[magic] == nil,
                  data.count - cursor >= 4 else { throw invalid("The file-list envelope is invalid.") }
            let size = Int(word(cursor)); cursor += 4
            guard size <= data.count - cursor else { throw invalid("A file-list frame is truncated.") }
            frames[magic] = data.subdata(in: cursor..<cursor + size); cursor += size
        }
        guard ended, let payload = frames[payloadMagic], let metadataData = frames[metadataMagic],
              let signatureData = frames[signatureMagic] else { throw invalid("The file list is incomplete.") }
        let metadata = try parseMetadata(metadataData)
        guard metadata.depot == depotID, metadata.gid == manifestGID else {
            throw invalid("The file list does not match the selected game version.")
        }
        var signatureDecoder = ProtobufDecoder(signatureData), signature = Data(), seen = Set<UInt32>()
        while let tag = try signatureDecoder.readTag() {
            if tag.fieldNumber == 1 {
                try single(1, &seen); try wire(tag.wireType, .lengthDelimited)
                signature = try signatureDecoder.readBytes(maximum: 8192)
            } else { try signatureDecoder.skip(wireType: tag.wireType) }
        }
        // SteamKit's cache serializer emits a present, empty signature frame.
        // Neither a populated field nor this parser is cryptographic proof.
        guard signature.count <= 8192 else { throw invalid("The file-list signature field is too large.") }

        var decoder = ProtobufDecoder(payload), files: [FileEntry] = [], paths = Set<String>()
        var chunkCount = 0, total: UInt64 = 0, compressed: UInt64 = 0
        while let tag = try decoder.readTag() {
            guard tag.fieldNumber == 1 else { try decoder.skip(wireType: tag.wireType); continue }
            try wire(tag.wireType, .lengthDelimited)
            guard files.count < maximumFiles else { throw invalid("The file list has too many entries.") }
            let entry = try parseFile(decoder.readBytes(), encrypted: metadata.encrypted,
                                      key: depotKey, chunkCount: &chunkCount)
            guard paths.insert(entry.filename).inserted else { throw invalid("The file list contains a duplicate path.") }
            if !entry.isDirectory && !entry.isSymlink {
                guard entry.size <= maximumTotalBytes - total else { throw invalid("The game exceeds the supported download size.") }
                total += entry.size
            }
            for chunk in entry.chunks {
                guard UInt64(chunk.compressedSize) <= maximumTotalBytes - compressed else {
                    throw invalid("The compressed download exceeds its size limit.")
                }
                compressed += UInt64(chunk.compressedSize)
            }
            files.append(entry)
        }
        try validateTree(files)
        return DepotManifest(depotID: depotID, manifestGID: manifestGID, creationTime: metadata.created,
                             filenamesWereEncrypted: metadata.encrypted, reportedUncompressedSize: metadata.disk,
                             reportedCompressedSize: metadata.compressed, totalUncompressedSize: total,
                             totalCompressedSize: compressed, files: files, signature: signature)
    }

    private static func parseMetadata(_ data: Data) throws -> Metadata {
        var decoder = ProtobufDecoder(data), result = Metadata(), seen = Set<UInt32>()
        while let tag = try decoder.readTag() {
            guard (1...9).contains(tag.fieldNumber) else { try decoder.skip(wireType: tag.wireType); continue }
            try single(tag.fieldNumber, &seen); try wire(tag.wireType, .varint)
            let value = try decoder.readVarint()
            switch tag.fieldNumber {
            case 1: result.depot = try uint32(value)
            case 2: result.gid = value
            case 3: result.created = try uint32(value)
            case 4:
                guard value <= 1 else { throw invalid("The filename encryption flag is invalid.") }
                result.encrypted = value != 0
            case 5: result.disk = value
            case 6: result.compressed = value
            default: _ = try uint32(value)
            }
        }
        guard result.depot != 0, result.gid != 0,
              result.disk <= maximumTotalBytes, result.compressed <= maximumTotalBytes else {
            throw invalid("The file-list metadata is missing or exceeds its limits.")
        }
        return result
    }

    private static func parseFile(_ data: Data, encrypted: Bool, key: Data?, chunkCount: inout Int) throws -> FileEntry {
        var decoder = ProtobufDecoder(data), name = "", target = "", size: UInt64 = 0, flags: UInt32 = 0
        var nameHash = Data(), contentHash = Data(), chunks: [ChunkEntry] = [], seen = Set<UInt32>()
        while let tag = try decoder.readTag() {
            if (1...7).contains(tag.fieldNumber) && tag.fieldNumber != 6 { try single(tag.fieldNumber, &seen) }
            switch tag.fieldNumber {
            case 1, 7:
                try wire(tag.wireType, .lengthDelimited)
                let value = try decoder.readString(maximum: 8192)
                if tag.fieldNumber == 1 { name = value } else { target = value }
            case 2, 3:
                try wire(tag.wireType, .varint); let value = try decoder.readVarint()
                if tag.fieldNumber == 2 { size = value } else { flags = try uint32(value) }
            case 4, 5:
                try wire(tag.wireType, .lengthDelimited); let value = try decoder.readBytes(maximum: 20)
                if tag.fieldNumber == 4 { nameHash = value } else { contentHash = value }
            case 6:
                try wire(tag.wireType, .lengthDelimited)
                guard chunkCount < maximumChunks else { throw invalid("The file list has too many chunks.") }
                chunks.append(try parseChunk(decoder.readBytes())); chunkCount += 1
            default: try decoder.skip(wireType: tag.wireType)
            }
        }
        guard size <= maximumFileBytes, nameHash.isEmpty || nameHash.count == 20,
              contentHash.isEmpty || contentHash.count == 20 else { throw invalid("A file entry exceeds its limits or has an invalid hash.") }
        let symlink = flags & 0x200 != 0, directory = flags & 0x40 != 0 && !symlink
        let decoded = try SteamContentCipher.filename(name, encrypted: encrypted, depotKey: key)
        let filename = try relativePath(decoded, directory: directory)
        var link: String?
        if symlink {
            guard !target.isEmpty else { throw invalid("A symbolic link has no target.") }
            link = try linkText(SteamContentCipher.filename(target, encrypted: encrypted, depotKey: key))
        } else if !target.isEmpty { throw invalid("A regular entry unexpectedly has a link target.") }
        if directory || symlink {
            guard chunks.isEmpty else { throw invalid("A directory or link contains file chunks.") }
        } else {
            guard size == 0 || (!chunks.isEmpty && contentHash.count == 20) else {
                throw invalid("A nonempty file has no chunks or content hash.")
            }
            var previousEnd: UInt64 = 0
            for chunk in chunks.sorted(by: { $0.offset < $1.offset }) {
                guard chunk.offset >= previousEnd, chunk.offset <= size,
                      UInt64(chunk.uncompressedSize) <= size - chunk.offset else {
                    throw invalid("A file chunk overlaps or exceeds its file.")
                }
                previousEnd = chunk.offset + UInt64(chunk.uncompressedSize)
            }
        }
        return FileEntry(filename: filename, size: size, flags: flags, filenameSHA1: nameHash,
                         contentSHA1: contentHash, chunks: chunks, linkTarget: link)
    }

    private static func parseChunk(_ data: Data) throws -> ChunkEntry {
        var decoder = ProtobufDecoder(data), sha = Data(), crc: UInt32 = 0, offset: UInt64 = 0
        var compressed: UInt32 = 0, original: UInt32 = 0, seen = Set<UInt32>()
        while let tag = try decoder.readTag() {
            if (1...5).contains(tag.fieldNumber) { try single(tag.fieldNumber, &seen) }
            switch tag.fieldNumber {
            case 1: try wire(tag.wireType, .lengthDelimited); sha = try decoder.readBytes(maximum: 20)
            case 2: try wire(tag.wireType, .fixed32); crc = try decoder.readFixed32()
            case 3, 4, 5:
                try wire(tag.wireType, .varint); let value = try decoder.readVarint()
                if tag.fieldNumber == 3 { offset = value }
                else if tag.fieldNumber == 4 { original = try uint32(value) }
                else { compressed = try uint32(value) }
            default: try decoder.skip(wireType: tag.wireType)
            }
        }
        guard sha.count == 20, original > 0, original <= maximumChunkBytes,
              compressed > 0, compressed <= maximumChunkBytes + 4096,
              offset <= UInt64(Int64.max) - UInt64(original) else { throw invalid("A chunk has invalid lengths, offset or hash.") }
        return ChunkEntry(sha: sha, crc: crc, offset: offset, compressedSize: compressed, uncompressedSize: original)
    }

    static func relativePath(_ raw: String, directory: Bool = false) throws -> String {
        var path = raw.replacingOccurrences(of: "\\", with: "/")
        if directory && path.hasSuffix("/") { path.removeLast() }
        guard !path.isEmpty, path.utf8.count <= 4096, !path.hasPrefix("/"),
              !path.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7f }) else {
            throw invalid("A downloaded path is invalid.")
        }
        let parts = path.components(separatedBy: "/")
        guard !parts[0].contains(":"), parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw invalid("A downloaded path leaves the game folder.")
        }
        return path // Preserve Mac case and spelling.
    }
    private static func linkText(_ target: String) throws -> String {
        let target = target.replacingOccurrences(of: "\\", with: "/")
        guard !target.isEmpty, target.utf8.count <= 4096, !target.hasPrefix("/"),
              !target.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7f }) else {
            throw invalid("A symbolic link has an invalid target.")
        }
        let components = target.components(separatedBy: "/")
        guard !components[0].contains(":"), components.allSatisfy({ !$0.isEmpty }) else {
            throw invalid("A symbolic link has an invalid path component.")
        }
        return target
    }

    /// Validate the complete selected tree again before writing, including all
    /// selected depots. No file or link may be used as a download directory.
    static func validateTree(_ files: [FileEntry]) throws {
        var entries: [String: FileEntry] = [:]
        for file in files {
            guard try relativePath(file.filename) == file.filename,
                  file.isSymlink == (file.linkTarget != nil) else {
                throw invalid("The selected file tree contains a noncanonical entry.")
            }
            guard entries.updateValue(file, forKey: file.filename) == nil else {
                throw invalid("The selected file tree contains duplicate paths.")
            }
        }
        var remainingSteps = 2_000_000
        for file in files {
            var parent = Array(file.filename.components(separatedBy: "/").dropLast())
            while !parent.isEmpty {
                guard remainingSteps > 0 else { throw invalid("The selected paths are too complex.") }
                remainingSteps -= 1
                if let entry = entries[parent.joined(separator: "/")], !entry.isDirectory {
                    throw invalid("A file or symbolic link is also used as a directory.")
                }
                parent.removeLast()
            }
            if let target = file.linkTarget {
                _ = try resolve(filename: file.filename, target: target, entries: entries, remainingSteps: &remainingSteps)
            }
        }
    }

    private static func resolve(filename: String, target: String, entries: [String: FileEntry], remainingSteps: inout Int) throws -> String {
        _ = try relativePath(filename)
        let target = try linkText(target)
        var parts = Array(filename.components(separatedBy: "/").dropLast())
        var pending = Array(target.components(separatedBy: "/").reversed())
        var followed = 0
        while let component = pending.popLast() {
            guard remainingSteps > 0 else { throw invalid("The selected paths are too complex.") }
            remainingSteps -= 1
            if component == "." { continue }
            if component == ".." {
                guard !parts.isEmpty else { throw invalid("A symbolic link leaves the game folder.") }
                parts.removeLast()
            } else {
                let path = (parts + [component]).joined(separator: "/")
                if let entry = entries[path], entry.isSymlink, let destination = entry.linkTarget {
                    followed += 1
                    guard followed <= 40 else { throw invalid("A symbolic-link chain is cyclic or too long.") }
                    pending.append(contentsOf: try linkText(destination).components(separatedBy: "/").reversed())
                } else {
                    if let entry = entries[path], !pending.isEmpty && !entry.isDirectory {
                        throw invalid("A symbolic link traverses a regular file.")
                    }
                    parts.append(component)
                }
            }
        }
        guard !parts.isEmpty else { throw invalid("A symbolic link targets the install root.") }
        return parts.joined(separator: "/")
    }
}
