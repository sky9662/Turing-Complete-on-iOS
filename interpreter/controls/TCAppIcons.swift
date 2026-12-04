// SPDX-License-Identifier: GPL-3.0-only
// Original vector circuit-gate app icon; no commercial artwork is used.
import Foundation

enum TCAppIcons {
    enum Invalid: Error { case image }
    static let files:[String:Int] = [
        "TCAppIcon20@2x.png":40,"TCAppIcon20@3x.png":60,
        "TCAppIcon29@2x.png":58,"TCAppIcon29@3x.png":87,
        "TCAppIcon40@2x.png":80,"TCAppIcon40@3x.png":120,
        "TCAppIcon60@2x.png":120,"TCAppIcon60@3x.png":180,
        "TCAppIcon76.png":76,"TCAppIcon76@2x.png":152,
        "TCAppIcon83@2x.png":167,"TCAppIcon1024.png":1024
    ]
    private static func primary(_ names:[String]) -> [String:Any] {
        ["CFBundlePrimaryIcon":["CFBundleIconFiles":names,"UIPrerenderedIcon":true]]
    }
    static var info:[String:Any] { [
        "CFBundleIcons":primary(["TCAppIcon20","TCAppIcon29","TCAppIcon40","TCAppIcon60"]),
        "CFBundleIcons~ipad":primary(["TCAppIcon20","TCAppIcon29","TCAppIcon40","TCAppIcon60","TCAppIcon76","TCAppIcon83"])
    ] }
    static func configure(_ target:inout [String:Any]) { for (key,value) in info { target[key]=value } }
    static func rootFiles(_ bundle:URL) throws -> [(String,URL)] {
        let root=bundle.appendingPathComponent("Frameworks/TCControls.framework/AppIcons")
        return try files.keys.sorted().map { name in
            let url=root.appendingPathComponent(name)
            let st=try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
            guard st.isRegularFile==true,st.isSymbolicLink != true,let size=st.fileSize,size>=33,size<=2*1024*1024 else { throw Invalid.image }
            let data=try Data(contentsOf:url)
            func big(_ p:Int)->Int { (0..<4).reduce(0){ ($0<<8)|Int(data[p+$1]) } }
            guard data.count==size,Array(data.prefix(8))==[137,80,78,71,13,10,26,10],
                  Array(data[12..<16])==Array("IHDR".utf8),big(16)==files[name],big(20)==files[name],
                  data[24]==8,data[25]==2 else { throw Invalid.image }
            return (name,url)
        }
    }
}
