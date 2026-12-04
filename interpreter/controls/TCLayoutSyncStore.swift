// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662
import Foundation

enum TCLayoutSyncStore {
    enum Invalid: Error { case conflict, fileType, coordination }
    /// The folder is explicitly chosen in Files; its security scope is owned
    /// by the caller. Never enumerates the folder or reads unrelated documents.
    static func exchange(folder: URL, backup: URL, base: TCLayoutLibrary,
                         local: TCLayoutLibrary) throws -> TCLayoutLibrary {
        try local.validate(); try base.validate()
        let target = folder.appendingPathComponent("TuringComplete-layouts-v1.json")
        var coordinationError: NSError?
        var outcome: Result<TCLayoutLibrary, Error>?
        NSFileCoordinator().coordinate(writingItemAt: target, options: .forMerging, error: &coordinationError) { url in
            outcome = Result {
                guard (NSFileVersion.unresolvedConflictVersionsOfItem(at: url) ?? []).isEmpty else { throw Invalid.conflict }
                let remote: TCLayoutLibrary
                let previous: Data?
                do {
                    let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                    guard info.isRegularFile == true, info.isSymbolicLink != true else { throw Invalid.fileType }
                    let stream = try FileHandle(forReadingFrom: url)
                    defer { try? stream.close() }
                    let bytes = try stream.read(upToCount: 1024 * 1024 + 1) ?? Data()
                    remote = try TCLayoutLibrary.decode(bytes); previous = bytes
                } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
                    // An unavailable/deleted shared document is not an explicit
                    // deletion of every saved layout on the device.
                    guard base.profiles.isEmpty else { throw Invalid.fileType }
                    remote = TCLayoutLibrary(profiles: []); previous = nil
                }
                let merged = try TCLayoutLibrary.merge(base: base, local: local, remote: remote)
                let bytes = try merged.encoded()
                if let previous, previous != bytes {
                    try FileManager.default.createDirectory(at: backup.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try previous.write(to: backup, options: .atomic)
                }
                if previous != bytes { try bytes.write(to: url, options: .atomic) }
                return merged
            }
        }
        if let coordinationError { throw coordinationError }
        guard let outcome else { throw Invalid.coordination }
        return try outcome.get()
    }
}
