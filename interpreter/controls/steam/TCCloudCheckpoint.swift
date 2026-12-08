// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662
import Foundation

// A receipt of an actually verified comparison/transfer, not a timestamp guess.
// Separate local/remote hashes retain an explicitly chosen one-sided file.
struct TCCloudCheckpoint: Codable, Equatable {
    struct Pair: Codable, Equatable { var local: String?; var remote: String? }
    var version = 1
    var account: String
    var root: String
    var files: [String: Pair]
    enum Decision: Equatable { case equal, upload, download, review }
    func decision(account: String, root: String, current: [String: Pair], equivalent: Set<String>) -> Decision {
        guard version == 1, self.account == account, self.root == root else { return .review }
        var localChanged = false, remoteChanged = false
        for path in Set(files.keys).union(current.keys) where !equivalent.contains(path) {
            let before = files[path] ?? Pair(), now = current[path] ?? Pair()
            let local = before.local != now.local, remote = before.remote != now.remote
            // Never propagate removal or replace a remote deletion automatically.
            if (local && now.local == nil) || (remote && now.remote == nil) { return .review }
            localChanged = localChanged || local; remoteChanged = remoteChanged || remote
        }
        if localChanged && remoteChanged { return .review }
        return localChanged ? .upload : remoteChanged ? .download : .equal
    }
    static func decision(base: Self?, account: String, root: String, current: [String: Pair], equivalent: Set<String>) -> Decision {
        let previous = base.flatMap { $0.account == account && $0.root == root ? $0 : nil }
        if Set(current.keys).isSubset(of: equivalent),
           previous.map({ Set($0.files.keys).isSubset(of:Set(current.keys)) }) ?? true { return .equal }
        if let previous { return previous.decision(account:account,root:root,current:current,equivalent:equivalent) }
        // First run on an empty device: downloading is unambiguous. Existing
        // progress without a receipt needs an explicit first choice.
        if !current.isEmpty && current.values.allSatisfy({ $0.local == nil && $0.remote != nil }) { return .download }
        return .review
    }
    static func read(_ url: URL) throws -> Self? {
        guard FileManager.default.fileExists(atPath:url.path) else { return nil }
        let attributes = try FileManager.default.attributesOfItem(atPath:url.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let size=attributes[.size] as? NSNumber,size.intValue <= 1024*1024 else { throw Invalid.record }
        let data = try Data(contentsOf:url,options:.mappedIfSafe)
        guard data.count <= 1024*1024 else { throw Invalid.record }
        let record = try JSONDecoder().decode(Self.self,from:data)
        try record.validate(); return record
    }
    func validate() throws {
        guard version == 1, !account.isEmpty, account.utf8.count <= 256,
              root.utf8.count <= 1024, files.count <= 2048 else { throw Invalid.record }
        for (path,pair) in files {
            guard !path.isEmpty,path.utf8.count <= 512 else { throw Invalid.record }
            for hash in [pair.local,pair.remote].compactMap({$0}) {
                guard [40,64].contains(hash.utf8.count),hash.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { throw Invalid.record }
            }
        }
    }
    func write(_ url: URL) throws {
        try validate()
        let data = try JSONEncoder().encode(self); guard data.count <= 1024*1024 else { throw Invalid.record }
        try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
        if FileManager.default.fileExists(atPath:url.path) {
            // Keep an unreadable or superseded receipt for recovery, not in saves.
            let old = try Data(contentsOf:url);guard old.count <= 1024*1024 else { throw Invalid.record }
            try old.write(to:url.appendingPathExtension("backup"),options:.atomic)
        }
        try data.write(to:url,options:.atomic)
    }
    enum Invalid: Error { case record }
}
