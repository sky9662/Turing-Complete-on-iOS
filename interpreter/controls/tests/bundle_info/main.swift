// SPDX-License-Identifier: GPL-3.0-only
import Foundation
let source:[String:Any]=[
    "CFBundleIdentifier":"org.example.ownedgame","CFBundleVersion":"167","CFBundleShortVersionString":"1.0",
    "CFBundleName":"Setup","CFBundleExecutable":"TCSetup","TCBootstrapOnly":true,
    "UIApplicationSceneManifest":["delegate":"TCSetupSceneDelegate"],
    "SteamToken":"must-not-copy","NSAppTransportSecurity":["NSAllowsArbitraryLoads":true],
    "UISupportedInterfaceOrientations":["invalid"],"embedded.mobileprovision":"must-not-copy"
]
let info=try TCGameBundleInfo.make(source)
precondition(info["CFBundleIdentifier"] as? String=="org.example.ownedgame" && info["CFBundleVersion"] as? String=="167")
precondition(info["CFBundleExecutable"] as? String=="Turing Complete" && info["CFBundleDisplayName"] as? String=="Turing Complete")
for key in ["TCBootstrapOnly","SteamToken","NSAppTransportSecurity","embedded.mobileprovision","UISupportedInterfaceOrientations"]{precondition(info[key]==nil)}
let manifest=info["UIApplicationSceneManifest"] as! [String:Any]
let configs=manifest["UISceneConfigurations"] as! [String:[[String:String]]]
precondition(configs["UIWindowSceneSessionRoleApplication"]?.first?["UISceneDelegateClassName"]=="ShimSceneDelegate")
precondition(manifest["UIApplicationSupportsMultipleScenes"] as? Bool==false)
precondition(info["UIRequiresFullScreen"] as? Bool==true && info["UIDeviceFamily"] as? [Int]==[1,2])
let bytes=try PropertyListSerialization.data(fromPropertyList:info,format:.xml,options:0)
let decoded=try PropertyListSerialization.propertyList(from:bytes,options:[],format:nil) as! [String:Any]
precondition(decoded["TCBootstrapOnly"]==nil && decoded["CFBundleVersion"] as? String=="167")
for invalid in [[String:Any](),["CFBundleIdentifier":"a/b","CFBundleVersion":"1"],["CFBundleIdentifier":"app.test","CFBundleVersion":1]] {
    do{_ = try TCGameBundleInfo.make(invalid);preconditionFailure("bad signed identity") }catch{}
}
print("Game bundle metadata: setup delegate/flag and private fields stripped; game scene/identity preserved; invalid identity refused PASS")
