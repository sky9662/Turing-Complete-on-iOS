// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662
// Steam request field construction follows pinned BCD SteamOwnedLibrary.swift
// (GPL-3.0-or-later; Madeira Converter Exception). The adapter and lifecycle
// policy below are independently authored. See steam/README.md for provenance.
import Foundation
import SwiftUI
import CryptoKit
import UIKit

struct TCCloudRow: Identifiable {
    var id: String { path }
    var path: String
    var local: Data?
    var remote: SteamCloudFile?
    var sameProgress = false
    var sameBytes: Bool {
        guard let local,let remote else { return false }
        return Data(Insecure.SHA1.hash(data:local)) == remote.sha
    }
    var same: Bool {
        sameBytes || sameProgress
    }
    var description: String { sameBytes ? "Identical" : sameProgress ? "Same progress" : local == nil ? "Only in Steam Cloud" : remote == nil ? "Only on this device" : "Different — choose which copy to keep" }
}

enum TCCloudDirection: String, CaseIterable, Identifiable {
    case ask, cloud, device
    var id: String { rawValue }
    var title: String { switch self { case .ask: return "Automatic · ask on conflicts"; case .cloud: return "Steam Cloud to this device"; case .device: return "This device to Steam Cloud" } }
}

@MainActor final class TCCloudModel: ObservableObject {
    static let shared = TCCloudModel()
    static let appID: UInt32 = 1444480
    static var support: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].resolvingSymlinksInPath() }
    static var game: URL { support.appendingPathComponent("Turing Complete", isDirectory: true) }
    static var store: URL { support.appendingPathComponent("TCCloud", isDirectory: true) }
    @Published var message = "Sign in to compare this device's progress with Steam Cloud."
    @Published var account: String? = TCSteamTokens.load()?.account
    @Published var qrImage: UIImage?
    @Published var qrLink: URL?
    @Published var busy = false
    @Published var authenticating = false
    @Published var guardPrompt: SteamGuardPrompt?
    @Published var guardSubmitting = false
    @Published var rows: [TCCloudRow] = []
    @Published var roots: [String] = []
    @Published var selectedRoot: String = "" { didSet { if !busy { rows = []; audited = nil } } }
    @Published var pending = FileManager.default.fileExists(atPath: TCCloudModel.store.appendingPathComponent("pending.json").path)
    @Published var startupBlocked = false
    @Published var startupCompleted = false
    @Published var startupOffline = false
    @Published var needsReview = false
    @Published var autoSync = UserDefaults.standard.object(forKey:"TCCloudAutoSync") as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoSync,forKey:"TCCloudAutoSync") }
    }
    @Published var launchDirection = TCCloudDirection(rawValue:UserDefaults.standard.string(forKey:"TCCloudLaunchDirection") ?? "ask") ?? .ask {
        didSet { UserDefaults.standard.set(launchDirection.rawValue,forKey:"TCCloudLaunchDirection") }
    }
    private var startupResume: (() -> Void)?
    var canSync: Bool { !busy && audited != nil }
    private let session = SteamSession()
    private let qr = SteamQRAuth()
    private let credentials = SteamCredentialAuth()
    private var signInTask: Task<Void, Never>?
    private var guardTask: Task<Void, Never>?
    private var contentProbeTask: Task<Void,Never>?
    private var gameSessionID: UUID?
    private var audited: SteamCloudListing?
    private var syncWork: Task<Void,Never>?
    private var cloudSyncRunning = false
    private var lastVerifiedUpload = ""
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid
    private var lifecycleInstalled = false
    private var checkpointTimer: Timer?
    private var lifecycleObservers: [NSObjectProtocol] = []
    private static var checkpointURL: URL { store.appendingPathComponent("verified-checkpoint.json") }
    private static var retryURL: URL { store.appendingPathComponent("upload-retry") }
    private static var uploadsAllowed: Bool {
        let env=ProcessInfo.processInfo.environment
        // Local-control tests remain read-only toward Steam unless explicitly
        // enabled. Normal user launches do not set either diagnostic variable.
        return env["TCI_LOCAL_CONTROL"] != "1" || env["TCI_CLOUD_ALLOW_UPLOAD"] == "1"
    }

    private func checkpointPairs(_ records: [TCCloudRow]) -> [String:TCCloudCheckpoint.Pair] {
        Dictionary(uniqueKeysWithValues:records.map { row in
            let local = row.local.map { TCCloudSnapshot.hash(row.path == "levels.txt" ? TCProgressRows.canonical($0) : $0) }
            return (row.path,.init(local:local,remote:row.remote.map { TCCloudSnapshot.hash($0.sha) }))
        })
    }
    private func rememberCheckpoint(_ records: [TCCloudRow]) throws {
        guard let account else { throw TCCloudError.invalid("Sign in before recording a sync checkpoint.") }
        try TCCloudCheckpoint(account:account.lowercased(),root:selectedRoot,files:checkpointPairs(records)).write(Self.checkpointURL)
        if FileManager.default.fileExists(atPath:Self.retryURL.path) { try FileManager.default.removeItem(at:Self.retryURL) }
    }
    private func automaticDecision() -> TCCloudCheckpoint.Decision {
        guard let account else { return .review }
        do {
            return TCCloudCheckpoint.decision(base:try TCCloudCheckpoint.read(Self.checkpointURL),
                account:account.lowercased(),root:selectedRoot,current:checkpointPairs(rows),
                equivalent:Set(rows.filter(\.same).map(\.path)))
        } catch { return .review }
    }
    private func finishBackgroundTime() {
        if backgroundTask != .invalid { UIApplication.shared.endBackgroundTask(backgroundTask);backgroundTask = .invalid }
    }
    private func requestBackgroundTime() {
        // Acquire before the asynchronous transfer, including a checkpoint
        // begun in foreground, so entering background cannot suspend it first.
        guard backgroundTask == .invalid else { return }
        backgroundTask=UIApplication.shared.beginBackgroundTask(withName:"Steam Cloud save sync") { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.syncWork?.cancel();self.finishBackgroundTime()
                await self.session.disconnectGracefully()
            }
        }
    }
    private func installLifecycleSync() {
        guard !lifecycleInstalled else { return };lifecycleInstalled=true
        let center=NotificationCenter.default
        for name in [UIApplication.didEnterBackgroundNotification,UIApplication.willTerminateNotification] {
            lifecycleObservers.append(center.addObserver(forName:name,object:nil,queue:.main) { [weak self] _ in
                MainActor.assumeIsolated { self?.syncAfterLeaving() }
            })
        }
        lifecycleObservers.append(center.addObserver(forName:UIApplication.didBecomeActiveNotification,object:nil,queue:.main) { [weak self] _ in
            Task { @MainActor in
                try? await Task.sleep(nanoseconds:600_000_000)
                guard let self,FileManager.default.fileExists(atPath:Self.retryURL.path) else { return }
                self.syncAfterLeaving(retryReview:true)
            }
        })
        // Save checkpoints during play as well: iOS cannot promise execution
        // after force quit. Unchanged progress does not start a network request.
        checkpointTimer=Timer.scheduledTimer(withTimeInterval:30,repeats:true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard UIApplication.shared.applicationState == .active else { return }
                self?.syncAfterLeaving()
            }
        }
    }
    private func syncAfterLeaving(retryReview:Bool=false) {
        guard Self.uploadsAllowed,autoSync,startupCompleted,!startupOffline,!startupBlocked,account != nil,!pending,(!needsReview || retryReview) else { return }
        if busy {
            if cloudSyncRunning { requestBackgroundTime() }
            return
        }
        do {
            guard let receipt=try TCCloudCheckpoint.read(Self.checkpointURL),receipt.account == account?.lowercased() else { return }
            let local=try TCCloudStore.capture(Self.game)
            let now=Dictionary(uniqueKeysWithValues:local.files.map { path,data in
                (path,TCCloudSnapshot.hash(path == "levels.txt" ? TCProgressRows.canonical(data) : data))
            })
            let before=receipt.files.compactMapValues(\.local)
            guard now != before else { return }
            try FileManager.default.createDirectory(at:Self.store,withIntermediateDirectories:true)
            try Data("pending\n".utf8).write(to:Self.retryURL,options:.atomic)
            requestBackgroundTime()
            compare(automatically:true)
        } catch { message="Automatic save sync is pending. Your local saves are preserved; open Steam Cloud to review." }
    }
    private func afterAutomaticComparison() {
        guard !Task.isCancelled,!busy,audited != nil else { finishBackgroundTime();return }
        switch automaticDecision() {
        case .equal:
            do { try rememberCheckpoint(rows);needsReview=false;message="Steam Cloud is up to date." }
            catch { message=friendly(error) }
            finishBackgroundTime()
        case .upload: upload()
        case .download:
            message="Steam Cloud has newer progress. Restart the game to apply it before play; local saves are preserved."
            needsReview=true;finishBackgroundTime()
        case .review:
            message="Both copies changed, or no verified sync checkpoint is available. Open Steam Cloud to choose which progress to keep."
            needsReview=true;finishBackgroundTime()
        }
    }

    init() {
        if account != nil { message = "Compare this device's progress with Steam Cloud before choosing a sync direction." }
        let url = Self.store.appendingPathComponent("startup-status.txt")
        if let raw = try? TCCloudStore.bounded(url), let status = String(data: raw, encoding: .utf8), raw.count <= 4096 {
            message += "\n" + status
        }
    }

    func beginStartup(resume:@escaping () -> Void) {
        guard startupResume == nil, !startupCompleted else { return }
        startupResume=resume;startupBlocked=true
        needsReview = account == nil
        installLifecycleSync()
        if account != nil { compare() } else { message="Sign in to sync progress before the game starts, or explicitly choose to play offline." }
        writeTestStatus()
    }
    private func finishStartup(offline:Bool=false) {
        guard startupBlocked, !busy, let resume=startupResume else { return }
        startupCompleted=true;startupOffline=offline;startupBlocked=false;startupResume=nil;needsReview=false
        writeTestStatus();resume()
    }
    func continueOffline() { guard !busy else { return };finishStartup(offline:true) }
    private func afterStartupComparison() {
        guard startupBlocked, !busy, audited != nil else { return }
        if autoSync ? automaticDecision() == .equal : rows.allSatisfy(\.same) {
            do { try cancelPending();try rememberCheckpoint(rows);finishStartup() } catch { needsReview=true;message=friendly(error) }
            return
        }
        let testPull=ProcessInfo.processInfo.environment["TCI_LOCAL_CONTROL"] == "1" && ProcessInfo.processInfo.environment["TCI_CLOUD_PULL"] == "1"
        if launchDirection == .cloud || testPull { download() }
        else if launchDirection == .device { upload() }
        else if autoSync {
            switch automaticDecision() {
            case .upload: upload()
            case .download: download()
            default: needsReview=true
            }
        } else { needsReview=true }
    }
    private func verifyStartup(_ previous:SteamCloudListing, direction:TCCloudDirection) async throws {
        try await current(previous)
        let local=try await stableLocal(), verified=try await comparable(previous,local)
        try await current(previous)
        guard try TCCloudStore.capture(Self.game) == local else { throw TCCloudError.invalid("Local progress changed while verifying sync. Compare again.") }
        let matches=verified.allSatisfy { direction == .cloud ? ($0.remote == nil || $0.same) : ($0.local == nil || $0.same) }
        guard matches else { throw TCCloudError.invalid("The selected sync direction has not been verified. The game is waiting; compare again.") }
        rows=verified;audited=previous
    }
    func beginQR() {
        guard !busy, account == nil else { return }
        busy = true; authenticating = true; message = "Approve this sign-in in your Steam app."
        qr.onNewChallenge = { [weak self] image, link in self?.qrImage = image; self?.qrLink = URL(string: link) }
        signInTask = Task {
            defer { busy = false; authenticating = false; qrImage = nil; qrLink = nil; signInTask = nil; qr.cancel(); if startupBlocked && account != nil { compare() } }
            do {
                qrImage = try await qr.beginQRAuth()
                if case .showingQR(_, let link) = qr.authState { qrLink = URL(string: link) }
                let token = try await qr.pollForConfirmation()
                try Task.checkCancellation()
                await session.disconnectGracefully()
                // A new account never inherits an earlier account's queued
                // download. The staged bytes and record remain in local history.
                try cancelPending()
                try TCSteamTokens(account: token.accountName, refresh: token.refreshToken, access: token.accessToken).save()
                account = token.accountName; launchDirection = .ask; rows = []; audited = nil
                message = "Signed in. Compare saves before choosing a sync direction."
            } catch is CancellationError { message = "Sign-in cancelled. Your saves are unchanged." }
            catch { message = friendly(error) }
        }
    }
    func beginPassword(username: String, password: String) {
        guard !busy, account == nil else { return }
        busy = true; authenticating = true; message = "Signing in securely with Steam…"
        signInTask = Task {
            defer {
                guardTask?.cancel(); guardTask = nil; guardSubmitting = false
                credentials.reset(); guardPrompt = nil
                busy = false; authenticating = false; signInTask = nil
                if startupBlocked && account != nil { compare() }
            }
            do {
                guardPrompt = try await credentials.begin(username: username, password: password)
                if let prompt = guardPrompt {
                    message = prompt.codeType == nil ? "Approve this sign-in in Steam, then return here." : "Enter your Steam Guard code, or approve the sign-in in Steam if offered."
                }
                let token = try await credentials.pollForTokens()
                try Task.checkCancellation()
                await session.disconnectGracefully()
                try Task.checkCancellation()
                try cancelPending()
                try TCSteamTokens(account: token.accountName, refresh: token.refreshToken, access: token.accessToken).save()
                account = token.accountName; launchDirection = .ask; rows = []; audited = nil
                message = "Signed in. Compare saves before choosing a sync direction."
            } catch is CancellationError { message = "Sign-in cancelled. Your saves are unchanged." }
            catch { message = friendly(error) }
        }
    }
    func submitGuardCode(_ code: String) {
        guard authenticating, let type = guardPrompt?.codeType, !guardSubmitting else { return }
        guardSubmitting = true
        guardTask = Task {
            defer { guardSubmitting = false; guardTask = nil }
            do {
                try await credentials.submitSteamGuardCode(code, type: type)
                if authenticating { message = "Steam Guard code sent. Waiting for Steam…" }
            } catch is CancellationError {}
            catch { if authenticating { message = friendly(error) } }
        }
    }
    func cancelSignIn() { signInTask?.cancel(); guardTask?.cancel() }
    // Share the authenticated account; serialize downloads with Cloud.
    // Only a separate staging tree is written, never active game saves.
    func withGameSession<T>(_ body:@MainActor (SteamSession) async throws -> T) async throws -> T {
        guard !busy,!authenticating,!startupBlocked,account != nil else {
            throw SteamError.authenticationFailed("Finish Steam sign-in and startup sync first.")
        }
        gameSessionID=UUID();busy=true
        defer { gameSessionID=nil;busy=false }
        do {
            try Task.checkCancellation();try await session.ensureConnected()
            guard session.connectionState == .authenticated,session.steamID>0 else { throw SteamError.disconnected }
            let value=try await body(session);try Task.checkCancellation()
            await session.disconnectGracefully();return value
        } catch { await session.disconnectGracefully();throw error }
    }
    func cancelGameSession() {
        guard let id=gameSessionID else { return }
        Task { if gameSessionID==id { await session.disconnectGracefully() } }
    }
    func signOut() {
        guard !busy else { return }
        Task {
            busy = true; defer { busy = false }
            do { try cancelPending(); await session.disconnectGracefully(); TCSteamTokens.clear(); account = nil; rows = []; audited = nil; roots = []; message = "Signed out. Local progress and backups are preserved." }
            catch { message = friendly(error) }
        }
    }
    func cancelPending() throws {
        let url = Self.store.appendingPathComponent("pending.json")
        if FileManager.default.fileExists(atPath: url.path) {
            _ = try TCCloudStore.bounded(url)
            try FileManager.default.moveItem(at: url, to: Self.store.appendingPathComponent("cancelled-" + UUID().uuidString + ".json"))
        }
        pending = false
    }
    private func call(_ method: SteamServiceMethod, _ encoder: ProtobufEncoder) async throws -> Data {
        try Task.checkCancellation()
        let reply = try await session.callServiceMethodWithResult(method: method, body: encoder.data, timeout: 30)
        try Task.checkCancellation()
        guard reply.eresult == 1 else { throw TCCloudError.invalid("Steam declined this cloud request (code \(reply.eresult)). Your local saves are unchanged.") }
        return reply.body
    }
    private func listing() async throws -> SteamCloudListing {
        try await session.ensureConnected()
        guard session.connectionState == .authenticated, session.steamID != 0 else { throw TCCloudError.invalid("Sign in to Steam first.") }
        var request = ProtobufEncoder(); request.writeUInt32(fieldNumber: 1, value: Self.appID); request.writeUInt64(fieldNumber: 2, value: 0)
        let result = try SteamCloudListing.parse(try await call(.cloudGetAppFileChangelist, request))
        guard result.files.count <= TCCloudStore.maxFiles else { throw TCCloudError.invalid("This cloud save has too many files for this version.") }
        var names = Set<String>(), bytes: UInt64 = 0
        for file in result.files where file.persistState == 0 {
            guard file.sha.count == 20, file.size <= UInt64(TCCloudStore.maxFile), file.path.utf8.count <= 1024,
                  names.insert(file.path.precomposedStringWithCanonicalMapping.lowercased()).inserted else { throw TCCloudError.invalid("Steam returned an invalid or duplicate cloud file.") }
            bytes += file.size
        }
        guard bytes <= UInt64(TCCloudStore.maxTotal) else { throw TCCloudError.invalid("The cloud saves exceed this version's size limit.") }
        return result
    }
    private func stableLocal() async throws -> TCCloudSnapshot {
        let first = try TCCloudStore.capture(Self.game)
        try await Task.sleep(nanoseconds: 400_000_000)
        guard try TCCloudStore.capture(Self.game) == first else { throw TCCloudError.invalid("The game is still writing progress. Wait a moment, then compare again.") }
        return first
    }
    private func signature(_ listing: SteamCloudListing) -> [String] {
        listing.files.map { "\($0.path)|\($0.persistState)|\($0.size)|\(TCCloudSnapshot.hash($0.sha))" }.sorted()
    }
    private func current(_ previous: SteamCloudListing) async throws {
        let fresh = try await listing()
        guard fresh.changeNumber == previous.changeNumber, signature(fresh) == signature(previous) else { throw TCCloudError.invalid("Steam Cloud changed on another device. Compare again before syncing.") }
    }
    private func mapped(_ listing: SteamCloudListing, _ local: TCCloudSnapshot, root: String) throws -> [TCCloudRow] {
        var found: [String: SteamCloudFile] = [:]
        for file in listing.files where file.persistState == 0 {
            guard let path = TCCloudStore.localPath(file.path), String(file.path.dropLast(path.count)) == root else { continue }
            guard found[path] == nil else { throw TCCloudError.invalid("Several cloud files map to the same save. Choose one cloud folder first.") }
            found[path] = file
        }
        return Set(found.keys).union(local.files.keys).sorted().map { TCCloudRow(path: $0, local: local.files[$0], remote: found[$0]) }
    }
    private func comparable(_ listing:SteamCloudListing,_ local:TCCloudSnapshot) async throws -> [TCCloudRow] {
        var records=try mapped(listing,local,root:selectedRoot)
        for i in records.indices where records[i].path == "levels.txt" && !records[i].sameBytes {
            if let here=records[i].local,let there=records[i].remote {
                records[i].sameProgress=TCProgressRows.equivalent(here,try await fetch(there))
            }
        }
        return records
    }
    func compare(automatically:Bool=false) {
        guard !busy, account != nil else { return }
        busy = true;cloudSyncRunning=true; rows = []; message = "Comparing saves…"
        syncWork=Task {
            defer {
                busy=false;cloudSyncRunning=false;writeTestStatus()
                if startupBlocked { afterStartupComparison() }
                else if automatically { afterAutomaticComparison() }
                else {
                    if audited != nil && (rows.allSatisfy(\.same) || automaticDecision() == .equal) {
                        do { try rememberCheckpoint(rows);needsReview=false }
                        catch { message=friendly(error) }
                    }
                    finishBackgroundTime()
                }
            }
            do {
                if startupBlocked && !FileManager.default.fileExists(atPath:Self.game.path) { try FileManager.default.createDirectory(at:Self.game,withIntermediateDirectories:true) }
                let remote = try await listing(), local = try await stableLocal()
                testListing = remote
                let choices = Set(remote.files.filter { $0.persistState == 0 }.compactMap { file -> String? in
                    guard let path = TCCloudStore.localPath(file.path) else { return nil }; return String(file.path.dropLast(path.count))
                }).sorted()
                roots = choices
                if choices.isEmpty && remote.files.allSatisfy({ $0.persistState != 0 }) {
                    rows=[];audited=local.files.isEmpty ? remote : nil
                    needsReview = !local.files.isEmpty
                    message=local.files.isEmpty ? "Steam Cloud and this device have no saved progress yet." : "Steam Cloud has no saved progress or verified save folder yet. Local progress is preserved. You can explicitly choose to play offline."
                    await session.disconnectGracefully();return
                }
                if choices.count == 1 { selectedRoot = choices[0] }
                else if let saved=try TCCloudCheckpoint.read(Self.checkpointURL),
                        saved.account == account?.lowercased(),choices.contains(saved.root) {
                    selectedRoot=saved.root
                }
                guard choices.contains(selectedRoot) else { audited = nil;needsReview=true; message = choices.isEmpty ? "No supported cloud save folder was found. No supported save path was returned by Steam. Your saves are preserved." : "This game has cloud saves for several platforms. Choose one folder and compare again."; await session.disconnectGracefully(); return }
                var compared = try mapped(remote,local,root:selectedRoot)
                var inspectedOrder = false
                for i in compared.indices where compared[i].path == "levels.txt" && !compared[i].sameBytes {
                    if let here=compared[i].local,let there=compared[i].remote {
                        let downloaded=try await fetch(there)
                        compared[i].sameProgress=TCProgressRows.equivalent(here,downloaded);inspectedOrder=true
                    }
                }
                if inspectedOrder {
                    try await current(remote)
                    guard try TCCloudStore.capture(Self.game) == local else { throw TCCloudError.invalid("Local progress changed during comparison. Compare again.") }
                }
                rows=compared;audited=remote
                let different = rows.filter { !$0.same }.count
                let countText=different == 1 ? "1 file differs" : "\(different) files differ"
                message = different == 0 ? "The selected progress matches Steam Cloud." : countText+". Choose which copy to use. Both sides are backed up before replacement."
                if pending { message += " A downloaded update is waiting for the next full app launch." }
            } catch { audited = nil;needsReview=true;message = friendly(error) }
            await session.disconnectGracefully()
        }
    }
    private func fetch(_ file: SteamCloudFile) async throws -> Data {
        var request = ProtobufEncoder(); request.writeUInt32(fieldNumber: 1, value: Self.appID); request.writeString(fieldNumber: 2, value: file.path)
        let info = try SteamCloudDownloadInfo.parse(try await call(.cloudClientFileDownload, request))
        return try await SteamCloudTransfer.fetch(info, expectedSHA: file.sha)
    }
    func download() {
        guard !busy, let previous = audited else { return }
        requestBackgroundTime()
        busy = true;cloudSyncRunning=true; message = "Downloading and checking Steam Cloud saves…"
        syncWork=Task {
            var ready=false
            defer { busy = false;cloudSyncRunning=false;writeTestStatus();finishBackgroundTime();if ready { finishStartup() } }
            do {
                try await current(previous)
                let local = try await stableLocal()
                let records = try mapped(previous, local, root: selectedRoot)
                var incoming: [String: Data] = [:]
                for row in records where !row.same { if let remote = row.remote { incoming[row.path] = try await fetch(remote) } }
                if incoming.isEmpty {
                    if startupBlocked { try cancelPending();try await verifyStartup(previous,direction:.cloud);try rememberCheckpoint(rows);ready=true }
                    message="The Steam Cloud copy is verified. Local-only saves are kept."
                    await session.disconnectGracefully();return
                }
                try await current(previous)
                guard try TCCloudStore.capture(Self.game) == local else { throw TCCloudError.invalid("Local progress changed during the download. The cloud and local saves are preserved; compare again.") }
                try cancelPending()
                try TCCloudStore.stage(incoming, expected: local, account: String(session.steamID), store: Self.store)
                pending = true; rows = []; audited = nil
                if startupBlocked {
                    guard try TCCloudStore.applyPending(game:Self.game,store:Self.store) else { throw TCCloudError.invalid("The verified download was not applied. The game is waiting.") }
                    pending=false;try await verifyStartup(previous,direction:.cloud);try rememberCheckpoint(rows);ready=true
                    message="Steam Cloud progress is verified and applied before game startup. Your previous copy is backed up."
                } else {
                    message="Download prepared. At the next full launch, Steam Cloud will be compared and synced before the game continues."
                }
            } catch { needsReview=true;message = friendly(error) }
            await session.disconnectGracefully()
        }
    }
    private func completeBatch(_ id: UInt64, success: Bool) async throws {
        var request = ProtobufEncoder(); request.writeUInt32(fieldNumber: 1, value: Self.appID)
        request.writeUInt64(fieldNumber: 2, value: id); request.writeUInt32(fieldNumber: 3, value: success ? 1 : 2)
        _ = try await call(.cloudCompleteAppUploadBatch, request)
    }
    // Development-only observation of this app's own Cloud panel. Never exports
    // tokens, account IDs, transfer URLs or game bytes. The USB harness may pull
    // only with a separate explicit launch opt-in; it has no upload action.
    private var testListing: SteamCloudListing?
    func writeTestStatus() {
        guard ProcessInfo.processInfo.environment["TCI_LOCAL_CONTROL"] == "1" else { return }
        let files: [[String: Any]] = (testListing?.files ?? []).map {
            ["path": $0.path, "size": $0.size, "sha1": $0.sha.map { String(format: "%02x", $0) }.joined(), "persist_state": $0.persistState]
        }
        let status: [String: Any] = ["schema": 1, "signed_in": account != nil,
            "busy": busy, "pending": pending, "message": message, "roots": roots,
            "selected_root": selectedRoot, "cloud_files": files,
            "different_files": rows.filter { !$0.same }.count,
            "startup_blocked":startupBlocked,"startup_completed":startupCompleted,"startup_offline":startupOffline,
            "launch_direction":launchDirection.rawValue,"uploads_permitted":Self.uploadsAllowed,
            "last_verified_upload":lastVerifiedUpload]
        guard let raw = try? JSONSerialization.data(withJSONObject: status, options: [.sortedKeys]), raw.count <= 8 * 1024 * 1024 else { return }
        let home = ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory()
        try? raw.write(to: URL(fileURLWithPath: home).appendingPathComponent("Documents/TCCloud-status.json"), options: .atomic)
    }
    func testDownload() -> Bool {
        guard ProcessInfo.processInfo.environment["TCI_LOCAL_CONTROL"] == "1",
              ProcessInfo.processInfo.environment["TCI_CLOUD_PULL"] == "1",
              !busy, account != nil, audited != nil, roots.count == 1, roots[0] == selectedRoot else { return false }
        download(); return true
    }

    // Explicitly opted-in, paired-USB development probe of this app's normal
    // authenticated content path. Only a manifest and one bounded verified
    // chunk are read into memory. Separate full-install opt-in writes only a
    // verified staging tree; neither route performs conversion or Cloud upload.
    func testContentDownload(install:Bool=false) -> Bool {
        let environment=ProcessInfo.processInfo.environment
        guard environment["TCI_LOCAL_CONTROL"] == "1",environment["TCI_CONTENT_PROBE"] == "1",
              !install || environment["TCI_CONTENT_INSTALL"] == "1",
              !busy,!authenticating,!pending,account != nil,contentProbeTask == nil else { return false }
        let documents=FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0]
        let configURL=documents.appendingPathComponent("TCContent-selection.json")
        let statusURL=documents.appendingPathComponent("TCContent-probe-status.json")
        // Read-only live metadata diagnostic uses the same production catalog.
        if let data=try? TCCloudStore.bounded(configURL),data.count<=4096,
           let selection=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any],
           selection["mode"] as? String == "catalog",(selection["schema"] as? NSNumber)?.intValue==1,
           let nonce=selection["nonce"] as? String,UUID(uuidString:nonce) != nil {
            contentProbeTask=Task {
                defer{contentProbeTask=nil}
                var record:[String:Any]=["schema":1,"nonce":nonce,"success":false,"phase":"failed"]
                do {
                    let value=try await withGameSession { session in
                        let version=try await SteamGameCatalog(session:session).current()
                        let hosts=try await SteamContentDirectory().servers(cell:session.cellID)
                        return (version,hosts.count)
                    }
                    record.merge(["success":true,"phase":"catalog_ready","manifest_id":String(value.0.manifest),
                                  "build_id":value.0.build ?? "","https_hosts":value.1,
                                  "game_content_downloaded":false,"cloud_upload":false]){_,new in new}
                } catch { record["reason"]="Official Steam metadata lookup did not complete." }
                if let data=try? JSONSerialization.data(withJSONObject:record,options:.sortedKeys){try? data.write(to:statusURL,options:.atomic)}
            }
            return true
        }
        guard let bytes=try? TCCloudStore.bounded(configURL),bytes.count<=4096,
              let config=(try? JSONSerialization.jsonObject(with:bytes)) as? [String:Any],
              (config["schema"] as? NSNumber)?.intValue == 1,
              (config["depot_id"] as? NSNumber)?.uint64Value == 1444482,
              let text=config["manifest_id"] as? String,text.utf8.count<=20,let gid=UInt64(text),gid>0,
              let hostName=config["host"] as? String,let host=try? SteamContentHost(hostName),
              let nonce=config["nonce"] as? String,UUID(uuidString:nonce) != nil else { return false }
        func write(_ values:[String:Any]) {
            var record=values;record["nonce"]=nonce
            guard let bytes=try? JSONSerialization.data(withJSONObject:record,options:[.sortedKeys]),bytes.count<=8192 else { return }
            try? bytes.write(to:statusURL,options:.atomic)
        }
        busy=true;write(["schema":1,"phase":"starting","success":false])
        contentProbeTask=Task {
            defer { busy=false;contentProbeTask=nil }
            do {
                let client=SteamContentDownload(session:session)
                let selection=SteamDepotSelection(depotID:1444482,manifestID:gid)
                let plan=try await client.manifest(selection,host:host)
                let chunks=plan.manifest.files.flatMap(\.chunks)
                write(["schema":1,"phase":"manifest_verified","success":false,"files":plan.manifest.files.count,"chunks":chunks.count])
                if install {
                    var lastUpdate=Date.distantPast
                    let payload=try await SteamContentInstall.prepare(plan,download:client,support:Self.support) { progress in
                        let now=Date()
                        if now.timeIntervalSince(lastUpdate)>=0.5 || progress.verifiedFiles==progress.totalFiles {
                            lastUpdate=now
                            write(["schema":1,"phase":"downloading","success":false,
                                "verified_files":progress.verifiedFiles,"total_files":progress.totalFiles,
                                "verified_bytes":progress.verifiedBytes,"total_bytes":progress.totalBytes,
                                "network_chunks":progress.networkChunks,"local_chunks":progress.localChunks])
                        }
                    }
                    write(["schema":1,"phase":"download_ready","success":true,"files":plan.manifest.files.count,
                        "chunks":chunks.count,"depot_id":selection.depotID,"manifest_id":String(gid),
                        "verified_files":plan.manifest.files.filter { !$0.isDirectory && !$0.isSymlink }.count,
                        "verified_bytes":plan.manifest.totalUncompressedSize,"payload_folder":payload.lastPathComponent])
                    return
                }
                guard let chunk=chunks.filter({ $0.uncompressedSize>=256 && $0.uncompressedSize<=2*1024*1024 }).min(by:{$0.uncompressedSize<$1.uncompressedSize}) else { throw SteamError.invalidMessage }
                let raw=try await client.chunk(chunk,from:plan)
                write(["schema":1,"phase":"chunk_verified","success":true,"files":plan.manifest.files.count,
                    "chunks":chunks.count,"depot_id":selection.depotID,"manifest_id":String(gid),
                    "first_chunk_bytes":raw.count,"first_chunk_sha1":chunk.shaHex])
            } catch is CancellationError {
                write(["schema":1,"phase":"cancelled","success":false])
            } catch {
                let reason:String
                switch error {
                case SteamError.contentHTTP(let code):reason="Content HTTP \(code)"
                case SteamError.contentRefused(let code):reason="Content authorization refused (HTTP \(code))"
                case SteamError.depotKeyNotFound:reason="Steam did not authorize this depot."
                case SteamError.manifestFetchFailed:reason="Steam did not provide a compatible selected manifest."
                case SteamError.decompressionFailed:reason="Content container decoding failed."
                case SteamError.checksumMismatch:reason="Downloaded bytes failed integrity checks."
                case SteamError.authenticationFailed:reason="Steam session/content authorization was declined."
                case SteamError.insufficientDiskSpace:reason="Not enough free storage for this staged game version."
                case SteamInstallError.io(let operation,let code):reason="Staging could not \(operation) (code \(code))."
                case SteamInstallError.invalid(let message):reason=message
                default:reason="Content request failed; the working game is preserved."
                }
                write(["schema":1,"phase":"failed","success":false,"reason":reason])
            }
        }
        return true
    }
    func cancelContentProbe() { contentProbeTask?.cancel() }
    func upload() {
        guard Self.uploadsAllowed else {
            needsReview=true;message="Cloud uploads are disabled in this local regression session. Production launches can sync normally.";return
        }
        guard !busy, (!pending || startupBlocked), let previous = audited else { return }
        requestBackgroundTime()
        busy = true;cloudSyncRunning=true; message = "Backing up both copies before upload…"
        syncWork=Task {
            var ready=false
            defer { busy = false;cloudSyncRunning=false;writeTestStatus();finishBackgroundTime();if ready { finishStartup() } }
            var batchID: UInt64 = 0
            do {
                if startupBlocked { try cancelPending() }
                try await current(previous)
                let local = try await stableLocal(), records = try await comparable(previous,local)
                let wanted = records.filter { !$0.same && $0.local != nil }
                guard !wanted.isEmpty else {
                    if startupBlocked { try await verifyStartup(previous,direction:.device) }
                    try rememberCheckpoint(try mapped(previous,local,root:selectedRoot))
                    ready=startupBlocked
                    message="This device checkpoint is verified in Steam Cloud."
                    await session.disconnectGracefully();return
                }
                let backup = Self.store.appendingPathComponent("upload-backup-" + UUID().uuidString)
                try TCCloudStore.writeFiles(local.files, root: backup.appendingPathComponent("device"))
                var oldCloud: [String: Data] = [:]
                for row in wanted { if let remote = row.remote { oldCloud[row.path] = try await fetch(remote) } }
                if !oldCloud.isEmpty { try TCCloudStore.writeFiles(oldCloud, root: backup.appendingPathComponent("cloud")) }
                try await current(previous)
                guard try TCCloudStore.capture(Self.game) == local else { throw TCCloudError.invalid("Local progress changed before upload. The backups are preserved; compare again.") }
                var begin = ProtobufEncoder(); begin.writeUInt32(fieldNumber: 1, value: Self.appID); begin.writeString(fieldNumber: 2, value: SteamDevice.name)
                for row in wanted { begin.writeString(fieldNumber: 3, value: row.remote?.path ?? selectedRoot + row.path) }
                begin.writeUInt64(fieldNumber: 5, value: try clientID())
                var batch = ProtobufDecoder(try await call(.cloudBeginAppUploadBatch, begin))
                while let tag = try batch.readTag() { if tag.fieldNumber == 1, tag.wireType == .varint { batchID = try batch.readVarint() } else { try batch.skip(wireType: tag.wireType) } }
                guard batchID != 0 else { throw TCCloudError.invalid("Steam did not open an upload batch.") }
                for row in wanted {
                    try Task.checkCancellation()
                    guard let bytes = row.local else { continue }
                    let sha = Data(Insecure.SHA1.hash(data: bytes)), path = row.remote?.path ?? selectedRoot + row.path
                    var request = ProtobufEncoder(); request.writeUInt32(fieldNumber: 1, value: Self.appID)
                    request.writeUInt32(fieldNumber: 2, value: UInt32(bytes.count)); request.writeUInt32(fieldNumber: 3, value: UInt32(bytes.count))
                    request.writeBytes(fieldNumber: 4, value: sha); request.writeUInt64(fieldNumber: 5, value: UInt64(Date().timeIntervalSince1970))
                    request.writeString(fieldNumber: 6, value: path); request.writeUInt32(fieldNumber: 7, value: 0xffff_ffff)
                    request.writeUInt32(fieldNumber: 9, value: session.cellID); request.writeUInt64(fieldNumber: 13, value: batchID)
                    let answer = try SteamCloudUploadBlock.parse(try await call(.cloudClientBeginFileUpload, request))
                    guard !answer.encrypt, !answer.blocks.isEmpty || bytes.isEmpty else { throw TCCloudError.invalid("Steam requested an unsupported upload format.") }
                    var sent = false
                    do { _ = try await SteamCloudTransfer.send(bytes, blocks: answer.blocks); sent = true } catch { sent = false }
                    var commit = ProtobufEncoder(); commit.writeBool(fieldNumber: 1, value: sent); commit.writeUInt32(fieldNumber: 2, value: Self.appID)
                    commit.writeBytes(fieldNumber: 3, value: sha); commit.writeString(fieldNumber: 4, value: path)
                    var reply = ProtobufDecoder(try await call(.cloudClientCommitFileUpload, commit)); var accepted = false
                    while let tag = try reply.readTag() { if tag.fieldNumber == 1, tag.wireType == .varint { accepted = try reply.readVarint() != 0 } else { try reply.skip(wireType: tag.wireType) } }
                    guard sent, accepted else { throw TCCloudError.invalid("Steam did not accept every save file. Local progress and both backups are preserved; compare again.") }
                }
                try await completeBatch(batchID, success: true); batchID = 0
                let final = try await listing()
                guard wanted.allSatisfy({ row in final.files.contains { $0.persistState == 0 && $0.path == (row.remote?.path ?? selectedRoot + row.path) && $0.sha == Data(Insecure.SHA1.hash(data: row.local!)) } }) else { throw TCCloudError.invalid("Steam has not confirmed the uploaded hashes. Compare again; both backups are preserved.") }
                let changed=Set(wanted.map { $0.remote?.path ?? selectedRoot+$0.path })
                func untouched(_ list:SteamCloudListing) -> [String] {
                    list.files.filter { !changed.contains($0.path) }.map { "\($0.path)|\($0.persistState)|\($0.size)|\(TCCloudSnapshot.hash($0.sha))" }.sorted()
                }
                guard untouched(previous) == untouched(final) else { throw TCCloudError.invalid("Other cloud saves changed during upload. Local progress is preserved; compare again.") }
                if startupBlocked { try await verifyStartup(final,direction:.device) }
                try rememberCheckpoint(try mapped(final,local,root:selectedRoot))
                ready=startupBlocked
                lastVerifiedUpload=UUID().uuidString
                needsReview=false
                rows = []; audited = nil; message = "Upload confirmed by Steam Cloud. The saved checkpoint and previous cloud copies are kept in local backups."
            } catch {
                if batchID != 0 { try? await completeBatch(batchID, success: false) }
                rows = []; audited = nil;needsReview=true; message = friendly(error)
            }
            await session.disconnectGracefully()
        }
    }
    private func clientID() throws -> UInt64 {
        let url = Self.store.appendingPathComponent("client-id")
        if FileManager.default.fileExists(atPath: url.path) {
            let raw = try TCCloudStore.bounded(url)
            guard let text = String(data: raw, encoding: .utf8), let id = UInt64(text), id != 0 else { throw TCCloudError.invalid("The local cloud client record is unreadable; it is preserved.") }
            return id
        }
        let id = UInt64.random(in: 1...UInt64(Int64.max)); try FileManager.default.createDirectory(at: Self.store, withIntermediateDirectories: true)
        try String(id).write(to: url, atomically: true, encoding: .utf8); return id
    }
    private func friendly(_ error: Error) -> String {
        if let e = error as? TCCloudError { return e.localizedDescription }
        if let e = error as? SteamFileError { return e.localizedDescription }
        if let e = error as? SteamError { return e.localizedDescription }
        if error is URLError { return "Steam could not be reached securely. Your saves are unchanged. Try again when connected." }
        return "The operation could not finish. Local saves and backups were preserved. Compare again before retrying."
    }
}

struct TCCloudView: View {
    var startup = false
    @ObservedObject var model = TCCloudModel.shared
    @Environment(\.dismiss) var dismiss
    @State private var choice: Bool?
    @State private var confirm = false
    @State private var username = ""
    @State private var password = ""
    @State private var guardCode = ""
    @State private var confirmOffline = false
    private var credentialFields: some View {
        Group {
            TextField("Steam account name", text: $username)
                .textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
            SecureField("Password", text: $password).textContentType(.password)
            Button("Sign in") {
                let entered = password; password = ""; guardCode = ""
                model.beginPassword(username: username, password: entered)
            }.disabled(username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty)
            Text("Your password is sent only to Steam and is not saved. Steam Guard is supported on this device.").font(.footnote)
            Button("Use a QR code instead") { password = ""; model.beginQR() }
        }
    }
    private var guardFields: some View {
        Group {
            if let prompt = model.guardPrompt {
                if let type = prompt.codeType {
                    Text(type == .email ? "Enter the code Steam emailed you." : "Enter the code from Steam Guard in your Steam app.")
                    if !prompt.hint.isEmpty { Text(prompt.hint).font(.footnote) }
                    TextField("Steam Guard code", text: $guardCode)
                        .textContentType(.oneTimeCode).textInputAutocapitalization(.characters).autocorrectionDisabled()
                    Button("Submit code") { let entered = guardCode; guardCode = ""; model.submitGuardCode(entered) }
                        .disabled(guardCode.trimmingCharacters(in: .whitespacesAndNewlines).count != 5 || model.guardSubmitting)
                }
                if prompt.canApprove { Text("You can also approve the sign-in in your Steam app, then return here.").font(.footnote) }
            }
        }
    }
    private var loginSection: some View {
        Section("Steam Cloud · Turing Complete") {
            Text(model.message)
            if model.busy { ProgressView() }
            if let account = model.account { Text("Signed in as \(account)") }
            else if !model.busy { credentialFields }
            guardFields
            if let image = model.qrImage {
                Image(uiImage: image).interpolation(.none).resizable().scaledToFit().frame(maxWidth: 260).padding(12).background(.white)
                Text("Scan with the Steam mobile app and approve the sign-in.")
                if let link = model.qrLink, link.scheme == "https", link.host == "s.team" { Link("Open in Steam", destination: link) }
            }
            if model.authenticating { Button("Cancel sign-in") { password = ""; guardCode = ""; model.cancelSignIn() } }
        }
    }
    var body: some View {
        NavigationStack {
            Group {
            if startup && !model.needsReview && model.account != nil {
                VStack(spacing:16) {
                    ProgressView()
                    Text("Syncing Steam Cloud…").font(.headline)
                    Text(model.message).font(.footnote).multilineTextAlignment(.center)
                }.padding(24).frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
            List {
                Section("Sync before starting the game") {
                    Picker("When progress differs",selection:$model.launchDirection) {
                        ForEach(TCCloudDirection.allCases) { Text($0.title).tag($0) }
                    }.disabled(model.busy)
                    Toggle("Automatic save sync",isOn:$model.autoSync).disabled(model.busy)
                    Text("Automatic uses the last verified checkpoint: local changes upload, cloud changes download before launch, and changes on both sides ask you. No checkpoint yet? Choose once. Missing files are preserved.").font(.footnote)
                    Text("Saves are checked during play and when leaving the app. iOS can interrupt an upload or force quit without warning; unfinished sync is retried on return or next launch.").font(.footnote)
                }
                loginSection
                if model.account != nil {
                    Section("Progress saves") {
                        if model.roots.count > 1 {
                            Picker("Cloud folder", selection: $model.selectedRoot) {
                                Text("Choose a folder").tag("")
                                ForEach(model.roots, id: \.self) { Text($0.isEmpty ? "Steam save folder" : $0).tag($0) }
                            }.disabled(model.busy)
                        }
                        Button("Compare saves") { model.compare() }.disabled(model.busy)
                        Button("Use Steam Cloud saves on this device") { choice = true; confirm = true }.disabled(!model.canSync)
                        Button("Send this device's saves to Steam Cloud") { choice = false; confirm = true }.disabled(!model.canSync || (model.pending && !model.startupBlocked))
                        DisclosureGroup("File details (\(model.rows.count))") {
                            ForEach(model.rows) { row in VStack(alignment: .leading) { Text(row.path); Text(row.description).font(.caption).foregroundStyle(.secondary) } }
                        }
                        if model.pending { Text("A verified download is waiting for a fresh startup comparison."); Button("Keep current progress; cancel pending download") { do { try model.cancelPending() } catch { model.message = "The pending record could not be changed. All copies are preserved." } }.disabled(model.busy) }
                    }
                    Section { Button("Sign out") { model.signOut() }.disabled(model.busy) }
                }
                if startup {
                    Section { Button("Play offline without syncing",role:.destructive) { confirmOffline=true }.disabled(model.busy) }
                }
                Section { Text("Only level progress and circuit saves are synced. Settings stay local; touch layouts have a separate optional iCloud setting. Downloads are applied after backup while the game waits at startup. A download requested during play waits for the next launch and a fresh comparison.").font(.footnote) }
            }
            }
            }.navigationTitle(startup ? "Sync before playing" : "Steam Cloud").toolbar { if !startup { Button("Done") { dismiss() }.disabled(model.busy) } }
            .interactiveDismissDisabled(model.busy)
            .confirmationDialog(choice == true ? "Use Steam Cloud progress?" : "Replace Steam Cloud with this device's checkpoint?", isPresented: $confirm, titleVisibility: .visible) {
                Button(choice == true ? (startup ? "Sync, then start game" : "Prepare for next launch") : "Back up and upload this device's checkpoint") { if choice == true { model.download() } else { model.upload() } }
                Button("Cancel", role: .cancel) {}
            } message: { Text(choice == true ? "Current progress is backed up before applying the download. Local-only saves are kept." : "Existing cloud files will be backed up locally before replacement. Steam-only files are kept.") }
            .confirmationDialog("Start without Steam Cloud sync?",isPresented:$confirmOffline,titleVisibility:.visible) {
                Button("Play offline this time",role:.destructive) { model.continueOffline() }
                Button("Keep waiting",role:.cancel) {}
            } message: { Text("The game will use this device's current progress. No queued cloud download will be applied automatically.") }
        }.preferredColorScheme(.dark)
            .onDisappear { password = ""; guardCode = "" }
    }
}
