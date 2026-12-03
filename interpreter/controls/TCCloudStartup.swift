// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662
import Foundation

// Called by the signed event framework's +load, before the game enters main.
// Deliberately file-only: no UI, Keychain queries, network, Steam session or
// main-actor model is initialized on this path.
@_cdecl("TCApplyPendingCloudBeforeGame")
public func TCApplyPendingCloudBeforeGame() {
    let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].resolvingSymlinksInPath()
    let game = support.appendingPathComponent("Turing Complete", isDirectory: true)
    let store = support.appendingPathComponent("TCCloud", isDirectory: true)
    guard FileManager.default.fileExists(atPath: store.appendingPathComponent("pending.json").path)
       || FileManager.default.fileExists(atPath: store.appendingPathComponent("transaction.json").path) else { return }
    do {
        let applied = try TCCloudStore.applyPending(game: game, store: store)
        try (applied ? "Cloud download applied before game startup. The previous save folder is backed up." : "No queued download.")
            .write(to: store.appendingPathComponent("startup-status.txt"), atomically: true, encoding: .utf8)
    } catch {
        try? "The cloud download was held for review. Open Steam Cloud and compare again; local data and backups are preserved."
            .write(to: store.appendingPathComponent("startup-status.txt"), atomically: true, encoding: .utf8)
    }
}
