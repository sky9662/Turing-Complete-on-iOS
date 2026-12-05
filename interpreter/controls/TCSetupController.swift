// SPDX-License-Identifier: GPL-3.0-only
// Source-only UIKit entry. No game initialization or external code execution.
import Foundation
import SwiftUI
import UIKit

@_cdecl("TCMakeSetupController")
public func TCMakeSetupController()->UnsafeMutableRawPointer {
    MainActor.assumeIsolated {
        let controller=UIHostingController(rootView:TCGameDownloadsView(setup:true))
        controller.view.backgroundColor = .systemBackground
        TCSetupDiagnostics.start()
        return Unmanaged.passRetained(controller).toOpaque()
    }
}

// Development opt-in, restricted to this app's fixed production actions. No
// password, arbitrary URL, filesystem path, manifest or OS touch input accepted.
@MainActor private enum TCSetupDiagnostics {
    static var timer:Timer?
    static var nonce="",reply="idle"
    static var previous:Data?
    static func start() {
        guard timer==nil,ProcessInfo.processInfo.environment["TCI_LOCAL_CONTROL"]=="1" else{return}
        timer=Timer.scheduledTimer(withTimeInterval:0.15,repeats:true){_ in Task{@MainActor in tick()}}
    }
    static func tick() {
        let documents=FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0]
        let url=documents.appendingPathComponent("TCSetup-command.json")
        if let values=try? url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),
           values.isRegularFile==true,values.isSymbolicLink != true,let size=values.fileSize,size>0,size<=1024,
           let data=try? Data(contentsOf:url),data.count<=1024,
           let request=(try? JSONSerialization.jsonObject(with:data)) as? [String:String],
           let id=request["nonce"],UUID(uuidString:id) != nil,id != nonce {
            nonce=id;reply="rejected"
            let model=TCGameDownloadsModel.shared
            switch request["action"] {
            case "status":reply="accepted"
            case "catalog" where !model.running:model.refresh();reply="accepted"
            case "download" where !model.running:
                if let raw=request["choice"],let choice=TCGameDownloadsModel.Choice(rawValue:raw) {
                    model.choice=choice
                    if model.canDownload{model.download();reply="accepted"}
                }
            case "cancel":model.cancel();reply="accepted"
            default:break
            }
        }
        let model=TCGameDownloadsModel.shared
        var status:[String:Any]=["schema":1,"nonce":nonce,"reply":reply,"phase":model.phase,
            "running":model.running,"signed_in":TCCloudModel.shared.account != nil,
            "build":Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "",
            "setup_only":true,"choice":model.choice.rawValue]
        status["server_attempt"]=model.serverAttempt
        if let code=model.failureCode{status["error_code"]=code}
        if let value=model.latest{status["latest_manifest"]=String(value.manifest);status["latest_build"]=value.build}
        if let value=model.exportURL{status["ipa_file"]=value.lastPathComponent}
        if let p=model.progress{status["verified_files"]=p.verifiedFiles;status["total_files"]=p.totalFiles}
        if let data=try? JSONSerialization.data(withJSONObject:status,options:.sortedKeys),data != previous {
            if (try? data.write(to:documents.appendingPathComponent("TCSetup-status.json"),options:.atomic)) != nil{previous=data}
        }
    }
}
