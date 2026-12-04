// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662
import Foundation
import CryptoKit

enum TCCloudError: LocalizedError {
    case invalid(String)
    var errorDescription: String? { if case .invalid(let text) = self { return text }; return nil }
}

struct TCCloudFile: Codable, Equatable {
    var path: String
    var hash: String
    var size: Int
}
struct TCCloudSnapshot: Equatable {
    var files: [String: Data]
    var manifest: [TCCloudFile] {
        files.keys.sorted().map { TCCloudFile(path: $0, hash: Self.hash(files[$0]!), size: files[$0]!.count) }
    }
    static func hash(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
}
struct TCCloudPending: Codable {
    var version = 1
    var account: String
    var id: String
    var expectedLocal: [TCCloudFile]
    var incoming: [TCCloudFile]
}

// Own game saves only. Control layouts, settings, credentials and game assets
// never enter a cloud plan. No deletion propagation in this first version.
enum TCCloudStore {
    static let maxFile = 16 * 1024 * 1024
    static let maxTotal = 64 * 1024 * 1024
    static let maxFiles = 2048
    static let fm = FileManager.default

    static func components(_ relative: String) throws -> [String] {
        let parts = relative.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard relative.utf8.count <= 512, !parts.isEmpty, parts.count <= 12,
              !relative.contains("\\"), !relative.contains(":"),
              parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.hasPrefix(".") &&
                  !$0.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) }) else {
            throw TCCloudError.invalid("The cloud save has an unsafe path.")
        }
        return parts
    }
    static func allowed(_ relative: String) -> Bool {
        guard let parts = try? components(relative) else { return false }
        return parts == ["levels.txt"] || (parts.count >= 3 && parts.first == "schematics" && parts.last == "circuit.data")
    }
    // Steam supplies the path under this fixed AppID. Map only known roots and
    // the game's own folder, never a caller-selected path on the device.
    static func localPath(_ remote: String) -> String? {
        let text = remote.replacingOccurrences(of: "\\", with: "/")
        if allowed(text) { return text }
        for root in ["SteamCloudDocuments", "MacAppSupport", "WinAppDataRoaming", "WinAppDataLocal", "WinAppData", "WinLocalAppData", "LinuxXdgDataHome"] {
            for prefix in ["%\(root)%/Turing Complete/", "%\(root)%Turing Complete/"] where text.hasPrefix(prefix) {
                let rest = String(text.dropFirst(prefix.count)); return allowed(rest) ? rest : nil
            }
        }
        return nil
    }
    static func checked(_ root: URL, _ relative: String, allowMissing: Bool = false) throws -> URL {
        let parts = try components(relative)
        var target = root
        let attrs = try fm.attributesOfItem(atPath: root.path)
        guard attrs[.type] as? FileAttributeType == .typeDirectory else { throw TCCloudError.invalid("The save folder is unavailable.") }
        // attributesOfItem above rejects an actual linked root. String equality
        // between standardized/resolved URLs also rejects legitimate Apple
        // /var versus /private/var aliases and directory URL spellings.
        for (index, part) in parts.enumerated() {
            target.appendPathComponent(part)
            if let attr = try? fm.attributesOfItem(atPath: target.path) {
                let kind = attr[.type] as? FileAttributeType
                guard kind != .typeSymbolicLink, index == parts.count - 1 ? kind == .typeRegular : kind == .typeDirectory else {
                    throw TCCloudError.invalid("A save path is not a regular file or directory.")
                }
            } else if !allowMissing { throw TCCloudError.invalid("A save file disappeared. Compare again.") }
        }
        return target
    }
    static func capture(_ root: URL, savesOnly: Bool = true) throws -> TCCloudSnapshot {
        _ = try checked(root, "levels.txt", allowMissing: true)
        let baseParts = root.resolvingSymlinksInPath().pathComponents
        var files: [String: Data] = [:], total = 0, folded = Set<String>()
        guard let scan = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey], options: [], errorHandler: { _, _ in false }) else {
            throw TCCloudError.invalid("Cannot read the save folder.")
        }
        var visited = 0
        while let url = scan.nextObject() as? URL {
            visited += 1
            guard visited <= 8192 else { throw TCCloudError.invalid("The save folder has too many entries.") }
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey])
            guard values.isSymbolicLink != true else { throw TCCloudError.invalid("A save contains a symbolic link.") }
            let childParts = url.resolvingSymlinksInPath().pathComponents
            guard childParts.count > baseParts.count, Array(childParts.prefix(baseParts.count)) == baseParts else {
                throw TCCloudError.invalid("A save path is outside the fixed game folder.")
            }
            let path = childParts.dropFirst(baseParts.count).joined(separator: "/")
            let parts = try components(path)
            guard folded.insert(path.precomposedStringWithCanonicalMapping.lowercased()).inserted else { throw TCCloudError.invalid("Save names collide on this device.") }
            if values.isDirectory == true { guard parts.count < 12 else { throw TCCloudError.invalid("The save folder is too deep.") }; continue }
            guard values.isRegularFile == true else { throw TCCloudError.invalid("A save is not a regular file.") }
            if savesOnly && !allowed(path) { continue }
            let checkedURL = try checked(root, path)
            let size = (try fm.attributesOfItem(atPath: checkedURL.path)[.size] as? NSNumber)?.intValue ?? -1
            guard size >= 0, size <= maxFile, total <= maxTotal - size, files.count < maxFiles else { throw TCCloudError.invalid("The saves exceed the sync size limit.") }
            let raw = try Data(contentsOf: checkedURL)
            guard raw.count == size else { throw TCCloudError.invalid("A save changed while being read. Compare again.") }
            total += raw.count; files[path] = raw
        }
        // NSDirectoryEnumerator may stop silently after an IO error. Traverse
        // again using explicit contentsOfDirectory for a complete census.
        func census(_ directory: URL, _ depth: Int) throws -> Int {
            guard depth <= 12 else { throw TCCloudError.invalid("Save depth exceeded.") }
            var count = 0
            for url in try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]) {
                count += 1
                let value = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                if value.isDirectory == true && value.isSymbolicLink != true { count += try census(url, depth + 1) }
                guard count <= 8192 else { throw TCCloudError.invalid("Save census exceeded.") }
            }
            return count
        }
        guard try census(root, 0) == visited else { throw TCCloudError.invalid("Saves changed during the comparison.") }
        return TCCloudSnapshot(files: files)
    }
    static func writeFiles(_ files: [String: Data], root: URL) throws {
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        for (path, data) in files {
            let target = try checked(root, path, allowMissing: true)
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: target, options: .atomic)
        }
    }
    static func stage(_ incoming: [String: Data], expected: TCCloudSnapshot, account: String, store: URL) throws {
        guard !incoming.isEmpty, incoming.keys.allSatisfy(allowed), incoming.count <= maxFiles,
              incoming.values.allSatisfy({ $0.count <= maxFile }), incoming.values.reduce(0, { $0 + $1.count }) <= maxTotal,
              (UInt64(account) ?? 0) > 0,
              !fm.fileExists(atPath: store.appendingPathComponent("pending.json").path) else { throw TCCloudError.invalid("Cannot stage these saves; an earlier pending copy is preserved.") }
        let id = UUID().uuidString
        let folder = store.appendingPathComponent(id, isDirectory: true)
        try writeFiles(incoming, root: folder)
        let verified = try capture(folder)
        guard verified.files == incoming else { throw TCCloudError.invalid("Staged saves failed verification.") }
        let pending = TCCloudPending(account: account, id: id, expectedLocal: expected.manifest, incoming: verified.manifest)
        let record = try JSONEncoder().encode(pending)
        guard record.count <= 1024 * 1024 else { throw TCCloudError.invalid("The pending manifest exceeds the startup size limit.") }
        try record.write(to: store.appendingPathComponent("pending.json"), options: .atomic)
    }
    // Recovery is file-only and can run before main. It never applies pending
    // downloads without a fresh authenticated comparison at the launch barrier.
    static func recoverInterrupted(game: URL, store: URL) throws {
        let marker = store.appendingPathComponent("transaction.json")
        if fm.fileExists(atPath: marker.path) {
            let recovery = try JSONDecoder().decode(TCCloudPending.self, from: bounded(marker))
            try validate(recovery)
            let old = store.appendingPathComponent("backup-" + recovery.id)
            if !fm.fileExists(atPath: game.path), fm.fileExists(atPath: old.path) { try fm.moveItem(at: old, to: game) }
            guard fm.fileExists(atPath: game.path) else { throw TCCloudError.invalid("The save recovery needs attention.") }
            // Never replay an interrupted transaction automatically.
            try fm.moveItem(at: marker, to: store.appendingPathComponent("interrupted-" + UUID().uuidString + ".json"))
            throw TCCloudError.invalid("An interrupted cloud update was preserved. Compare again.")
        }
    }
    // Apply while the game is parked at the launch barrier. The complete old
    // directory is retained and a journal protects the two-move transaction.
    static func applyPending(game: URL, store: URL, trace: (String) -> Void = { _ in }) throws -> Bool {
        trace("recovery")
        try recoverInterrupted(game:game,store:store)
        let marker = store.appendingPathComponent("transaction.json")
        let url = store.appendingPathComponent("pending.json")
        guard fm.fileExists(atPath: url.path) else { return false }
        trace("read-pending")
        let pending = try JSONDecoder().decode(TCCloudPending.self, from: bounded(url))
        try validate(pending)
        trace("capture-local-progress")
        let local = try capture(game)
        trace("compare-local-progress")
        guard local.manifest == pending.expectedLocal else { throw TCCloudError.invalid("Local progress changed after the download. Both copies are preserved; compare again.") }
        trace("capture-staged-progress")
        let downloaded = try capture(store.appendingPathComponent(pending.id))
        guard downloaded.manifest == pending.incoming else { throw TCCloudError.invalid("The staged cloud saves changed. Both copies are preserved.") }
        trace("capture-complete-original")
        let original = try capture(game, savesOnly: false)
        var merged = original.files
        downloaded.files.forEach { merged[$0.key] = $0.value }
        let prepared = game.deletingLastPathComponent().appendingPathComponent("TCCloud-prepared-" + pending.id)
        guard !fm.fileExists(atPath: prepared.path) else { throw TCCloudError.invalid("A previous cloud copy is preserved. Compare again.") }
        trace("prepare-merged-copy")
        try writeFiles(merged, root: prepared)
        guard try capture(prepared, savesOnly: false).files == merged, try capture(game, savesOnly: false).files == original.files else { throw TCCloudError.invalid("Save verification failed before applying cloud data.") }
        let old = store.appendingPathComponent("backup-" + pending.id)
        guard !fm.fileExists(atPath: old.path) else { throw TCCloudError.invalid("The previous backup is preserved.") }
        trace("journal-before-swap")
        try JSONEncoder().encode(pending).write(to: marker, options: .atomic)
        try fm.moveItem(at: game, to: old)
        do { try fm.moveItem(at: prepared, to: game) }
        catch { try fm.moveItem(at: old, to: game); throw error }
        trace("archive-committed-records")
        try fm.moveItem(at: url, to: store.appendingPathComponent("applied-" + pending.id + ".json"))
        // Keep transaction history instead of deleting it; it contains hashes,
        // never tokens. Old save data and staging data are kept locally as well.
        try fm.moveItem(at: marker, to: store.appendingPathComponent("committed-" + pending.id + ".json"))
        return true
    }
    static func bounded(_ url: URL) throws -> Data {
        let attrs = try fm.attributesOfItem(atPath: url.path)
        guard attrs[.type] as? FileAttributeType == .typeRegular, ((attrs[.size] as? NSNumber)?.intValue ?? maxTotal) <= 1024 * 1024 else { throw TCCloudError.invalid("Invalid cloud transaction record.") }
        return try Data(contentsOf: url)
    }
    static func validate(_ pending: TCCloudPending) throws {
        guard pending.version == 1, (UInt64(pending.account) ?? 0) > 0, UUID(uuidString: pending.id) != nil,
              !pending.incoming.isEmpty, pending.incoming.count <= maxFiles, pending.expectedLocal.count <= maxFiles else { throw TCCloudError.invalid("Invalid cloud transaction.") }
        for entries in [pending.incoming, pending.expectedLocal] {
            var names = Set<String>(), total = 0
            for file in entries {
                guard allowed(file.path), file.hash.count == 64, file.hash.allSatisfy({ $0.isHexDigit }), file.size >= 0, file.size <= maxFile,
                      names.insert(file.path.precomposedStringWithCanonicalMapping.lowercased()).inserted else { throw TCCloudError.invalid("Invalid cloud file manifest.") }
                total += file.size
            }
            guard total <= maxTotal else { throw TCCloudError.invalid("Cloud manifest exceeds the sync limit.") }
        }
    }
}
