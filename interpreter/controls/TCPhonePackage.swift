// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662. Own-container unsigned IPA; normal signing is separate.
import Foundation
import CryptoKit
import Darwin

enum TCPhonePackage {
    enum Invalid: Error { case source, resource, io, space }
    struct Result: Sendable {
        let file, sha256: String
        let bytes: UInt64
        let resources, libraries, imports: Int
    }
    private struct BundleFile { let relative: String, url: URL, size: UInt64, executable: Bool }
    private static func read(_ fd: Int32, offset: UInt64, count: Int) throws -> Data {
        var data = Data(count:count)
        try data.withUnsafeMutableBytes { (buffer:UnsafeMutableRawBufferPointer) in
            var done = 0
            while done < count {
                try Task.checkCancellation()
                let n = pread(fd,buffer.baseAddress!.advanced(by:done),count-done,off_t(offset)+off_t(done))
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { throw Invalid.io }; done += n
            }
        }
        return data
    }
    private static func bundleFiles(_ bundle: URL) throws -> [BundleFile] {
        var files: [BundleFile] = []
        let keys: Set<URLResourceKey> = [.isRegularFileKey,.isDirectoryKey,.isSymbolicLinkKey,.fileSizeKey]
        func add(_ url: URL, relative: String, executable: Bool = false) throws {
            let info = try url.resourceValues(forKeys:keys)
            guard info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize,
                  size >= 0, size <= 128*1024*1024 else { throw Invalid.source }
            files.append(BundleFile(relative:relative,url:url,size:UInt64(size),executable:executable))
        }
        func tree(_ relative: String, framework: String? = nil) throws {
            let root = bundle.appendingPathComponent(relative)
            var failed = false
            guard let iterator = FileManager.default.enumerator(at:root,includingPropertiesForKeys:Array(keys),
                errorHandler:{ _,_ in failed = true; return false }) else { throw Invalid.source }
            for case let url as URL in iterator {
                let info = try url.resourceValues(forKeys:keys)
                guard info.isSymbolicLink != true else { throw Invalid.source }
                let parts = url.pathComponents
                if parts.contains("_CodeSignature") || [".DS_Store","embedded.mobileprovision"].contains(url.lastPathComponent) {
                    iterator.skipDescendants(); continue
                }
                guard url.path.hasPrefix(bundle.path+"/") else { throw Invalid.source }
                let path = String(url.path.dropFirst(bundle.path.count+1))
                if info.isDirectory == true { continue }
                let executable = framework.map { path == "Frameworks/\($0).framework/\($0)" } ?? false
                try add(url,relative:path,executable:executable)
                guard files.count <= 10000 else { throw Invalid.source }
            }
            guard !failed else { throw Invalid.source }
            if let framework {
                guard files.contains(where:{ $0.relative == relative+"/"+framework }),
                      files.contains(where:{ $0.relative == relative+"/Info.plist" }) else { throw Invalid.source }
            }
        }
        for name in TCConversionValidation.frameworks { try tree("Frameworks/\(name).framework",framework:name) }
        for (name,url) in try TCAppIcons.rootFiles(bundle) { try add(url,relative:name) }
        try add(bundle.appendingPathComponent("UPSTREAM-LICENSE.txt"),relative:"UPSTREAM-LICENSE.txt")
        try add(bundle.appendingPathComponent("TCControls-source.tgz"),relative:"TCControls-source.tgz")
        if FileManager.default.fileExists(atPath:bundle.appendingPathComponent("ThirdParty").path) { try tree("ThirdParty") }
        return files.sorted { $0.relative < $1.relative }
    }
    static func run(payload: Int32, conversion: Int32, receipt: SteamInstallReceipt,
                    macPrefix: String, images: [TCConversionJob.Image], documents: URL, bundle: URL) throws -> Result {
        var imageBytes: [String:Data] = [:]
        for image in images {
            let data = try TCConversionJob.read(conversion,image.name+".ios.unsigned",maximum:128*1024*1024)
            guard data.count == image.output_bytes, TCConversionJob.hex(data) == image.output_sha256 else { throw Invalid.source }
            imageBytes[image.name] = data
        }
        let validation = try TCConversionValidation.validate(imageBytes,bundle:bundle)
        guard macPrefix.hasSuffix("Contents/MacOS/") else { throw Invalid.source }
        let resourcePrefix = String(macPrefix.dropLast("Contents/MacOS/".count))+"Contents/Resources/"
        let resources = receipt.entries.filter { $0.path.hasPrefix(resourcePrefix) && $0.flags & 0x40 == 0 }
        guard !resources.isEmpty, resources.count <= 20000,
              resources.allSatisfy({ $0.flags & 0x200 == 0 && $0.sha1.count == 20 && $0.size <= UInt64(UInt32.max) }) else { throw Invalid.resource }
        let reserved: Set<String> = Set(["frameworks","info.plist","turing complete","upstream-license.txt","thirdparty",
            "tccontrols-source.tgz","_codesignature","embedded.mobileprovision"]+TCAppIcons.files.keys.map{$0.lowercased()})
        for entry in resources {
            let relative = String(entry.path.dropFirst(resourcePrefix.count)), first = relative.split(separator:"/").first.map(String.init) ?? ""
            guard !first.isEmpty, !reserved.contains(first.lowercased()) else { throw Invalid.resource }
        }
        for required in ["asset","campaign","translations"] {
            guard resources.contains(where: { $0.path.hasPrefix(resourcePrefix+required+"/") }) else { throw Invalid.resource }
        }
        let sdk = try bundleFiles(bundle)
        var estimate: UInt64 = 1024*1024
        for size in resources.map(\.size)+sdk.map(\.size)+imageBytes.values.map({ UInt64($0.count) }) {
            guard size <= UInt64(UInt32.max)-estimate else { throw Invalid.space }; estimate += size
        }
        let root = TCInstallOpenRoot(documents.resolvingSymlinksInPath().path)
        guard root >= 0 else { throw Invalid.io }; defer { close(root) }
        var space = statfs()
        guard fstatfs(root,&space) == 0, UInt64(space.f_bavail)*UInt64(space.f_bsize) >= estimate+64*1024*1024 else { throw Invalid.space }
        let file = "TuringComplete-phone-"+UUID().uuidString+".ipa", temporary = file+".new"
        let fd = TCInstallCreateFile(root,temporary)
        guard fd >= 0 else { throw Invalid.io }
        var published = false
        defer { close(fd); if !published { unlinkat(root,temporary,0) } }
        let zip = TCStoredZIP(fd:fd), prefix = "Payload/TuringComplete.app/"
        var info: [String:Any] = [:]
        for key in ["CFBundleIdentifier","CFBundleName","CFBundleDisplayName","CFBundleVersion","CFBundleShortVersionString",
            "CFBundleDevelopmentRegion","MinimumOSVersion","UIDeviceFamily","UILaunchScreen","UIRequiresFullScreen",
            "UIStatusBarHidden","UIApplicationSceneManifest","UISupportedInterfaceOrientations","UISupportedInterfaceOrientations~ipad"] {
            info[key] = Bundle.main.infoDictionary?[key]
        }
        guard let identifier = info["CFBundleIdentifier"] as? String, !identifier.isEmpty,
              info["UIApplicationSceneManifest"] != nil else { throw Invalid.source }
        info["CFBundleExecutable"] = "Turing Complete"; info["CFBundlePackageType"] = "APPL"
        info["LSRequiresIPhoneOS"] = true; info["UIFileSharingEnabled"] = true; info["LSSupportsOpeningDocumentsInPlace"] = true
        TCAppIcons.configure(&info)
        TCOrientationSupport.configure(&info)
        let plist = try PropertyListSerialization.data(fromPropertyList:info,format:.xml,options:0)
        try zip.add(name:prefix+"Info.plist",data:plist)
        for name in TCConversionPaths.images {
            let relative = name.hasSuffix(".dylib") ? "Frameworks/"+name : name
            try zip.add(name:prefix+relative,executable:true,data:imageBytes[name]!)
        }
        for entry in resources.sorted(by:{ $0.path < $1.path }) {
            let relative = String(entry.path.dropFirst(resourcePrefix.count))
            if relative.split(separator:"/").contains(where:{ [".DS_Store","_CodeSignature","embedded.mobileprovision"].contains(String($0)) }) { continue }
            var observed: UInt64 = 0
            let source = TCInstallReadFile(payload,entry.path,entry.size,&observed)
            guard source >= 0, observed == entry.size else { if source >= 0 { close(source) }; throw Invalid.source }
            defer { close(source) }
            var sha = Insecure.SHA1()
            try zip.add(name:prefix+relative,executable:false,length:entry.size) { offset,count in
                let data = try read(source,offset:offset,count:count); sha.update(data:data); return data
            }
            guard Data(sha.finalize()) == entry.sha1 else { throw Invalid.source }
        }
        for entry in sdk {
            // The signed app bundle is immutable. The source path is from the
            // fixed SDK whitelist above, never from a downloaded path.
            let source = open(entry.url.path,O_RDONLY|O_NOFOLLOW|O_CLOEXEC)
            guard source >= 0 else { throw Invalid.source }; defer { close(source) }
            var st = stat()
            guard fstat(source,&st) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_size == off_t(entry.size) else { throw Invalid.source }
            try zip.add(name:prefix+entry.relative,executable:entry.executable,length:entry.size) { offset,count in
                try read(source,offset:offset,count:count)
            }
        }
        try zip.finish()
        var st = stat(); guard fstat(fd,&st) == 0, st.st_size > 0 else { throw Invalid.io }
        let length = UInt64(st.st_size); var sha = SHA256(), cursor: UInt64 = 0
        while cursor < length {
            let count = Int(min(UInt64(256*1024),length-cursor))
            sha.update(data:try read(fd,offset:cursor,count:count)); cursor += UInt64(count)
        }
        let digest = sha.finalize().map { String(format:"%02x",$0) }.joined()
        guard renameat(root,temporary,root,file) == 0, fsync(root) == 0 else { throw Invalid.io }
        published = true
        return Result(file:file,sha256:digest,bytes:length,resources:resources.count,libraries:validation.libraries,imports:validation.imports)
    }
}
