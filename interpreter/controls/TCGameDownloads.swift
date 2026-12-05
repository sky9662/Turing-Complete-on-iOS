// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662. Official owned-game download, private staging/export.
import Foundation
import SwiftUI
import UIKit

@MainActor final class TCGameDownloadsModel: ObservableObject {
    static let shared=TCGameDownloadsModel()
    static let tested:UInt64=2610613588877235445
    enum Choice:String,CaseIterable,Identifiable {
        case tested,latest
        var id:String{rawValue}
        var title:String{self == .tested ? "Tested version (2.1.334)" : "Latest Steam version"}
    }
    @Published var choice=Choice.tested
    @Published var latest:SteamGameVersion?
    @Published var running=false
    @Published var phase="idle"
    @Published var failureCode:String?
    @Published var serverAttempt=0
    @Published var message="Download your purchased Mac edition from Steam, then prepare its iPhone/iPad app on this device."
    @Published var progress:SteamInstallProgress?
    @Published var exportURL:URL?
    private var task:Task<Void,Never>?
    var canDownload:Bool{!running && TCCloudModel.shared.account != nil && (choice == .tested || latest != nil)}
    func cancel(){task?.cancel();TCCloudModel.shared.cancelGameSession()}
    private func begin(_ work:@escaping @MainActor () async throws->Void) {
        guard !running else{return};running=true;phase="running";progress=nil;failureCode=nil;serverAttempt=0
        task=Task {
            defer{running=false;task=nil}
            do{try await work();try Task.checkCancellation();phase="complete"}
            catch is CancellationError{phase="cancelled";message="Cancelled. Verified downloads are kept so you can retry."}
            catch {
                failureCode=SteamContentRecovery.code(error)
                if case SteamInstallError.io(_,let code)=error{failureCode="staging_io_\(code)"}
                phase=Task.isCancelled ? "cancelled" : "failed"
                if Task.isCancelled{message="Cancelled. Verified downloads are kept so you can retry."}
                else {
                    switch error {
                    case SteamError.depotKeyNotFound,SteamError.contentRefused,SteamError.logonDenied:
                        message="Steam did not authorize this download. Check that this account owns the game and try signing in again."
                    case SteamError.insufficientDiskSpace,TCPhonePackage.Invalid.space:
                        message="Not enough free storage to prepare this game. Free some space, then retry."
                    case SteamError.checksumMismatch:
                        message="Downloaded files failed verification. Retry the download."
                    case SteamError.appInfoNotFound,SteamError.invalidMessage:
                        message="Steam did not return a supported Mac version. Try again later."
                    case SteamError.contentHTTP(429):
                        message="Steam is limiting downloads right now. Wait a while, then retry."
                    case SteamError.transportFailed,SteamError.connectionTimeout,SteamError.disconnected,SteamError.noServersAvailable,SteamError.contentHTTP:
                        message="Steam could not be reached. Check the connection and retry."
                    default:message="This version could not be prepared. The installed game, progress and previous exported app are preserved. Try the tested version."
                    }
                }
            }
        }
    }
    func refresh() {
        begin {
            self.message="Checking the latest Mac version on Steam…"
            let value=try await TCCloudModel.shared.withGameSession { session in try await SteamGameCatalog(session:session).current() }
            self.latest=value;self.message="Steam's latest Mac version is available. The tested version remains the default."
        }
    }
    func download() {
        guard canDownload else{return}
        let selected=choice
        guard let manifest=(selected == .tested ? Self.tested : latest?.manifest) else{return}
        begin {
            self.message="Authorizing this game download with Steam…"
            try await TCCloudModel.shared.withGameSession { session in
                let hosts=try await SteamContentDirectory().servers(cell:session.cellID)
                let client=SteamContentDownload(session:session)
                let selection=SteamDepotSelection(depotID:1444482,manifestID:manifest)
                try await SteamContentRecovery.run(hosts:hosts,retry:{ index in
                    self.serverAttempt=index
                    self.message="Connection interrupted. Trying another Steam download server…"
                }) { host in
                    let plan=try await client.manifest(selection,host:host)
                    self.message="Downloading and verifying game files…"
                    var last=Date.distantPast
                    _ = try await SteamContentInstall.prepare(plan,download:client,support:TCCloudModel.support) { value in
                        let now=Date()
                        if now.timeIntervalSince(last)>=0.3 || value.verifiedFiles==value.totalFiles{last=now;self.progress=value}
                    }
                }
            }
            try Task.checkCancellation();self.message="Preparing the app on this device…"
            let support=TCCloudModel.support,documents=FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0]
            let adapter=try TCConversionJob.bundledAdapter(),bundle=Bundle.main.bundleURL
            let conversion=Task.detached(priority:.utility){try TCConversionJob.run(support:support,manifest:manifest,adapter:adapter,documents:documents,bundle:bundle,package:true)}
            let result=try await withTaskCancellationHandler(operation:{try await conversion.value},onCancel:{conversion.cancel()})
            try Task.checkCancellation()
            guard let archive=result.package,!archive.file.contains("/"),archive.file.hasSuffix(".ipa") else{throw TCPhonePackage.Invalid.source}
            self.exportURL=documents.appendingPathComponent(archive.file)
            self.message="Ready. Save the IPA or open it with your usual on-device installer, then open the installed game."
        }
    }
}

private struct TCIPAExport:UIViewControllerRepresentable {
    let url:URL
    func makeUIViewController(context:Context)->UIActivityViewController{UIActivityViewController(activityItems:[url],applicationActivities:nil)}
    func updateUIViewController(_ controller:UIActivityViewController,context:Context){}
}
struct TCGameDownloadsView:View {
    var setup=false
    @ObservedObject var model=TCGameDownloadsModel.shared
    @ObservedObject var account=TCCloudModel.shared
    @Environment(\.dismiss) var dismiss
    @State private var signIn=false
    @State private var share=false
    var body:some View {
        NavigationStack {
            Form {
                Section("Steam account") {
                    if let name=account.account{Text("Signed in as \(name)")}
                    Button(account.account == nil ? "Sign in with account & password" : "Manage Steam account"){signIn=true}
                        .disabled(model.running || account.busy)
                }
                Section("Game version") {
                    Picker("Download",selection:$model.choice){ForEach(TCGameDownloadsModel.Choice.allCases){Text($0.title).tag($0)}}
                        .pickerStyle(.inline).disabled(model.running)
                    if let latest=model.latest,let build=latest.build{Text("Latest Steam build: \(build)").font(.footnote)}
                    Text("The tested version has run on a real device. A newer version may need additional compatibility work. Older versions remain subject to Steam availability.").font(.footnote)
                    Button("Check latest version"){model.refresh()}.disabled(model.running || account.busy || account.account == nil)
                }
                Section {
                    Text(model.message)
                    if model.running{ProgressView()}
                    if let p=model.progress,p.totalBytes>0 {
                        ProgressView(value:Double(p.verifiedBytes),total:Double(p.totalBytes))
                        Text("\(p.verifiedFiles) of \(p.totalFiles) files verified").font(.footnote)
                    }
                    Button("Download & prepare app"){model.download()}.disabled(!model.canDownload || account.busy)
                    if model.running{Button("Cancel",role:.cancel){model.cancel()}}
                    if model.exportURL != nil{Button("Save or install IPA…"){share=true}}
                } footer:{Text("Your installed game and saves are preserved. Downloading does not upload progress to Steam Cloud.")}
            }.navigationTitle("Download game")
                .toolbar{if !setup{ToolbarItem(placement:.confirmationAction){Button("Done"){dismiss()}}}}
        }.sheet(isPresented:$signIn){TCCloudView()}
            .sheet(isPresented:$share){if let url=model.exportURL{TCIPAExport(url:url)}}
            .onChange(of:account.account){_,value in if value != nil{signIn=false}}
    }
}
