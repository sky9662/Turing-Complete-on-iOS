// SPDX-License-Identifier: GPL-3.0-only
// Build game metadata from an explicit whitelist, including after setup-only UI.
import Foundation

enum TCGameBundleInfo {
    enum Invalid:Error{case identity}
    static func make(_ source:[String:Any]) throws -> [String:Any] {
        guard let identifier=source["CFBundleIdentifier"] as? String,!identifier.isEmpty,identifier.utf8.count<=255,
              identifier.utf8.allSatisfy({(48...57).contains($0)||(65...90).contains($0)||(97...122).contains($0)||$0==45||$0==46}),
              let version=source["CFBundleVersion"] as? String,!version.isEmpty else{throw Invalid.identity}
        var result:[String:Any]=[
            "CFBundleIdentifier":identifier,"CFBundleVersion":version,
            "CFBundleExecutable":"Turing Complete","CFBundleName":"Turing Complete","CFBundleDisplayName":"Turing Complete",
            "CFBundlePackageType":"APPL","MinimumOSVersion":"17.0","UIDeviceFamily":[1,2],
            "LSRequiresIPhoneOS":true,"UIFileSharingEnabled":true,"LSSupportsOpeningDocumentsInPlace":true,
            "UIRequiresFullScreen":true,"UIStatusBarHidden":true,"UILaunchScreen":[:],
            "UIApplicationSceneManifest":["UIApplicationSupportsMultipleScenes":false,
                "UISceneConfigurations":["UIWindowSceneSessionRoleApplication":[[
                    "UISceneConfigurationName":"Default","UISceneDelegateClassName":"ShimSceneDelegate"]]]]
        ]
        for key in ["CFBundleShortVersionString","CFBundleDevelopmentRegion"]{result[key]=source[key]}
        // Never copy setup flags, delegates, credentials, signer data or ATS exceptions.
        return result
    }
}
