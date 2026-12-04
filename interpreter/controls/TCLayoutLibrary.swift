// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662
import Foundation

/// Only saved controls cross devices. Local visibility, sensitivity and the
/// active/in-progress editor remain device preferences.
struct TCLayoutLibrary: Codable, Equatable {
    var version = 1
    var profiles: [TCLayoutProfile]
    static func decode(_ data: Data) throws -> Self {
        guard data.count <= 1024 * 1024 else { throw TCLayoutStore.Invalid.bounds }
        let value = try JSONDecoder().decode(Self.self, from: data)
        try value.validate(); return value
    }
    func validate() throws {
        guard version == 1 else { throw TCLayoutStore.Invalid.version }
        try TCLayoutStore.validate(TCLayoutDocument(items: [], profiles: profiles))
    }
    func encoded() throws -> Data {
        try validate()
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(self)
        guard data.count <= 1024 * 1024 else { throw TCLayoutStore.Invalid.bounds }
        return data
    }

    /// Three-way merge, including deletions. A simultaneous change/deletion
    /// preserves both variants by assigning the incoming variant a new ID.
    /// Hitting the capacity limit stops the transaction instead of dropping any.
    static func merge(base: Self, local: Self, remote: Self) throws -> Self {
        try base.validate(); try local.validate(); try remote.validate()
        let b = Dictionary(uniqueKeysWithValues: base.profiles.map { ($0.id, $0) })
        let l = Dictionary(uniqueKeysWithValues: local.profiles.map { ($0.id, $0) })
        let r = Dictionary(uniqueKeysWithValues: remote.profiles.map { ($0.id, $0) })
        var result: [TCLayoutProfile] = []
        for id in Set(b.keys).union(l.keys).union(r.keys).sorted() {
            let before = b[id], here = l[id], there = r[id]
            if here == there { if let here { result.append(here) }; continue }
            if here == before { if let there { result.append(there) }; continue }
            if there == before { if let here { result.append(here) }; continue }
            if let here { result.append(here) }
            if var there {
                there.id = UUID().uuidString
                there.name = String(there.name.prefix(68)) + " (conflict)"
                result.append(there)
            }
        }
        let value = Self(profiles: result.sorted { $0.id < $1.id }); try value.validate(); return value
    }
}
