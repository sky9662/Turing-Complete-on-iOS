// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662
import Foundation
import UIKit
import SwiftUI

@_cdecl("TCBeginCloudStartup")
public func TCBeginCloudStartup(_ opaque:UnsafeMutableRawPointer,
    _ completion:@convention(c) (UnsafeMutableRawPointer?) -> Void,_ context:UnsafeMutableRawPointer?) {
    guard Thread.isMainThread else { return }
    MainActor.assumeIsolated {
        let parent=Unmanaged<UIViewController>.fromOpaque(opaque).takeUnretainedValue()
        let host=UIHostingController(rootView:TCCloudView(startup:true))
        parent.addChild(host);host.view.frame=parent.view.bounds
        host.view.autoresizingMask=[.flexibleWidth,.flexibleHeight];host.view.layer.zPosition=90010
        parent.view.addSubview(host.view);host.didMove(toParent:parent)
        var timer:Timer?
        if ProcessInfo.processInfo.environment["TCI_LOCAL_CONTROL"] == "1" {
            timer=Timer.scheduledTimer(withTimeInterval:0.1,repeats:true) { _ in TCReadLocalControlWhileStarting() }
        }
        TCCloudModel.shared.beginStartup {
            timer?.invalidate();timer=nil
            host.willMove(toParent:nil);host.view.removeFromSuperview();host.removeFromParent()
            completion(context)
        }
    }
}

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
        phase = "recovery"
        try TCCloudStore.recoverInterrupted(game:game,store:store)
        try "Steam Cloud will be compared before game startup. Queued downloads require a fresh comparison."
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
