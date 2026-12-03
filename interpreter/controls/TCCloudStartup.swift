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
    var phase = "begin"
    do {
        let applied = try TCCloudStore.applyPending(game: game, store: store, trace: { phase = $0 })
        try (applied ? "Cloud download applied before game startup. The previous save folder is backed up." : "No queued download.")
            .write(to: store.appendingPathComponent("startup-status.txt"), atomically: true, encoding: .utf8)
    } catch {
        let record = TCCloudDiagnostic(phase: phase, reason: cloudDiagnosticReason(error))
        try? JSONEncoder().encode(record).write(to: store.appendingPathComponent("startup-diagnostic.json"), options: .atomic)
        try? "The cloud download was held for review. Open Steam Cloud and compare again; local data and backups are preserved."
            .write(to: store.appendingPathComponent("startup-status.txt"), atomically: true, encoding: .utf8)
    }
}

private struct TCCloudDiagnostic: Codable { var phase: String; var reason: String }
private func cloudDiagnosticReason(_ error: Error) -> String {
    if let known = error as? TCCloudError { return known.localizedDescription }
    let cocoa = error as NSError
    // Codes only. No container paths, userInfo, tokens or account information.
    return cocoa.domain + ":" + String(cocoa.code)
}
func TCWriteCloudCaptureDiagnostic() {
    let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].resolvingSymlinksInPath()
    let store = support.appendingPathComponent("TCCloud", isDirectory: true)
    do {
        let snapshot = try TCCloudStore.capture(support.appendingPathComponent("Turing Complete"))
        try JSONEncoder().encode(snapshot.manifest).write(to: store.appendingPathComponent("capture-manifest.json"), options: .atomic)
    } catch {
        let record = TCCloudDiagnostic(phase: "capture-after-startup", reason: cloudDiagnosticReason(error))
        try? JSONEncoder().encode(record).write(to: store.appendingPathComponent("capture-diagnostic.json"), options: .atomic)
    }
}
