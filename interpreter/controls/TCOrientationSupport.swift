// SPDX-License-Identifier: GPL-3.0-only
// Normal per-scene UIKit geometry requests; never change the system rotation lock.
import Foundation
import UIKit

enum TCOrientationSupport {
    static let phone=["UIInterfaceOrientationPortrait","UIInterfaceOrientationLandscapeLeft","UIInterfaceOrientationLandscapeRight"]
    static let pad=phone+["UIInterfaceOrientationPortraitUpsideDown"]
    static func configure(_ info:inout [String:Any]) {
        info["UISupportedInterfaceOrientations"]=phone
        info["UISupportedInterfaceOrientations~ipad"]=pad
    }
    @MainActor static func request(_ scene:UIWindowScene,mode:Int) {
        guard ProcessInfo.processInfo.environment["TCI_LOCAL_CONTROL"]=="1",(0...2).contains(mode) else { return }
        let orientations:[UIInterfaceOrientation]=[.portrait,.landscapeLeft,.landscapeRight]
        let masks:[UIInterfaceOrientationMask]=[.portrait,.landscapeLeft,.landscapeRight]
        let desired=orientations[mode]
        let requestID=UUID().uuidString
        func write(_ phase:String,_ error:Int?=nil) {
            let bounds=scene.coordinateSpace.bounds
            var record:[String:Any]=["schema":1,"request_id":requestID,"phase":phase,"requested":desired.rawValue,
                "observed":scene.interfaceOrientation.rawValue,"matches":scene.interfaceOrientation==desired,
                "width":bounds.width,"height":bounds.height]
            if let error { record["error_code"]=error }
            let url=FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0].appendingPathComponent("TCI-orientation-request.json")
            if let data=try? JSONSerialization.data(withJSONObject:record,options:.sortedKeys){try? data.write(to:url,options:.atomic)}
        }
        write("requested")
        for window in scene.windows { window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations() }
        let preferences=UIWindowScene.GeometryPreferences.iOS(interfaceOrientations:masks[mode])
        scene.requestGeometryUpdate(preferences) { error in
            Task { @MainActor in write("request_failed",(error as NSError).code) }
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+0.8){write("observed")}
    }
}
