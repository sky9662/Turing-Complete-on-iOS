// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662
import Foundation

struct TCLayoutProfile: Codable, Equatable {
    var id: String
    var name: String
    var items: [BCDTouchItem]
}
struct TCLayoutDocument: Codable, Equatable {
    var version = 1
    var items: [BCDTouchItem]
    var profiles: [TCLayoutProfile] = []
    var activeID = "builtin.turing"
    var visible = false
    var opacity = 0.7
    var layoutScale = 1.0
    var sensitivity = 1.0
    var trackpad = true
    // Optional so existing v1 documents decode without a migration or rewrite.
    var fullScreenTrackpad: Bool? = nil
    var gridSnap: Bool? = nil
    var acceleration: Double? = nil
}
enum TCLayoutStore {
    enum Invalid: Error { case version, bounds, duplicate, action }
    static func validate(_ doc: TCLayoutDocument) throws {
        guard doc.version == 1 else { throw Invalid.version }
        guard doc.profiles.count <= 32, doc.opacity.isFinite, (0.15...1).contains(doc.opacity),
              doc.layoutScale.isFinite, (0.5...2).contains(doc.layoutScale),
              doc.sensitivity.isFinite, (0.25...3).contains(doc.sensitivity) else { throw Invalid.bounds }
        if let acceleration=doc.acceleration {
            guard acceleration.isFinite, (0...1).contains(acceleration) else { throw Invalid.bounds }
        }
        guard Set(doc.profiles.map(\.id)).count == doc.profiles.count else { throw Invalid.duplicate }
        guard TCBuiltInLayouts.contains(doc.activeID) || doc.activeID == "" || doc.profiles.contains(where: { $0.id == doc.activeID }) else { throw Invalid.bounds }
        for profile in doc.profiles {
            guard !profile.id.isEmpty, !TCBuiltInLayouts.contains(profile.id), profile.name.count <= 80 else { throw Invalid.bounds }
        }
        for items in [doc.items] + doc.profiles.map(\.items) {
            guard items.count <= 64 else { throw Invalid.bounds }
            guard Set(items.map(\.id)).count == items.count else { throw Invalid.duplicate }
            for item in items {
                guard item.x.isFinite, item.y.isFinite, (0...1).contains(item.x), (0...1).contains(item.y),
                      item.scale.isFinite, BCDTouchGeometry.scaleRange.contains(item.scale),
                      (item.customText?.count ?? 0) <= 80 else { throw Invalid.bounds }
                guard item.padLink == nil, !item.action.isPad else { throw Invalid.action }
                if case .key(let key) = item.action { guard (0...255).contains(key) else { throw Invalid.action } }
                if case .rectangle(let aspect)? = item.customShape {
                    guard aspect.isFinite, BCDTouchCustomShape.aspects.contains(aspect) else { throw Invalid.bounds }
                }
            }
        }
    }
    static func read(_ url: URL) throws -> TCLayoutDocument {
        let data = try Data(contentsOf: url)
        guard data.count <= 1024 * 1024 else { throw Invalid.bounds }
        let doc = try JSONDecoder().decode(TCLayoutDocument.self, from: data)
        try validate(doc)
        return doc
    }
    static func write(_ doc: TCLayoutDocument, to url: URL) throws {
        try validate(doc)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(doc)
        guard data.count <= 1024 * 1024 else { throw Invalid.bounds }
        // Keep the previous known-valid configuration. Never replace an unreadable file.
        if FileManager.default.fileExists(atPath: url.path) {
            _ = try read(url)
            try Data(contentsOf: url).write(to: url.appendingPathExtension("backup"), options: .atomic)
        }
        try data.write(to: url, options: .atomic)
    }
}
