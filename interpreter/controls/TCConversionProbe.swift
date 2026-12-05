// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662. Own-app opt-in; unsigned bytes remain data.
import Foundation
import CryptoKit
import Darwin

private final class TCConversionAnchor: NSObject {}
private enum TCConversionFailure: Error { case invalid, io, unsupported }


enum TCConversionJob {
    static func bundledAdapter() throws -> Data {
        guard let url=Bundle(for:TCConversionAnchor.self).url(forResource:"trampoline",withExtension:"o") else { throw TCConversionFailure.io }
        let data=try Data(contentsOf:url)
        guard !data.isEmpty,data.count<=128*1024 else { throw TCConversionFailure.invalid };return data
    }
    struct Image: Codable, Sendable { let name: String, source_sha256: String, output_sha256: String; let output_bytes: Int }
    struct Result: Sendable { let source: String, output: String; let size: Int; let images: [Image]; let package: TCPhonePackage.Result? }
    static func hex(_ data: Data) -> String { SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined() }
    static func converted(_ input: Data, adapter: Data? = nil, name: String) throws -> Data {
        var pointer: UnsafeMutablePointer<UInt8>?, size = 0
        let rc: Int32
        if let adapter {
            rc = input.withUnsafeBytes { bytes in adapter.withUnsafeBytes { object in
                TCPrepareMachO(bytes.bindMemory(to:UInt8.self).baseAddress,input.count,
                    object.bindMemory(to:UInt8.self).baseAddress,adapter.count,&pointer,&size)
            } }
        } else {
            let pairs = try TCConversionPaths.mappings(input)
            var strings: [UnsafeMutablePointer<CChar>] = []
            defer { strings.forEach { Darwin.free($0) } }
            for (source,destination) in pairs {
                for path in [source,destination] {
                    guard let value = strdup(path) else { throw TCConversionFailure.io }
                    strings.append(value)
                }
            }
            let mappings = pairs.indices.map { TCPathMapping(source:UnsafePointer(strings[$0*2]),destination:UnsafePointer(strings[$0*2+1])) }
            func withOptional<T>(_ text: String?, _ body: (UnsafePointer<CChar>?) throws -> T) rethrows -> T {
                if let text { return try text.withCString(body) }
                return try body(nil)
            }
            rc = input.withUnsafeBytes { bytes in mappings.withUnsafeBufferPointer { table in
                withOptional(name.hasSuffix(".dylib") ? "@rpath/"+name : nil) { id in
                    withOptional(name == "Turing Complete" ? "@executable_path/Frameworks" : nil) { rpath in
                        withOptional(name == "Turing Complete" ? TCConversionPaths.events : nil) { events in
                            TCRetagMachO(bytes.bindMemory(to:UInt8.self).baseAddress,input.count,table.baseAddress,table.count,
                                id,rpath,events,&pointer,&size)
                        }
                    }
                }
            } }
        }
        guard rc == 0, let pointer, size > 0, size <= 128*1024*1024 else { throw TCConversionFailure.unsupported }
        defer { TCConverterFree(pointer) }
        return Data(bytes:pointer,count:size)
    }
    static func audio(_ input: Data) throws -> Data {
        var pointer: UnsafeMutablePointer<UInt8>?, size = 0
        let rc = input.withUnsafeBytes { bytes in
            TCRetargetAudio(bytes.bindMemory(to:UInt8.self).baseAddress,input.count,&pointer,&size)
        }
        guard rc == 0, let pointer, size == input.count else { throw TCConversionFailure.unsupported }
        defer { TCConverterFree(pointer) }
        return Data(bytes:pointer,count:size)
    }
    static func viewport(_ input: Data) throws -> Data {
        var pointer: UnsafeMutablePointer<UInt8>?, size = 0
        let rc = input.withUnsafeBytes { bytes in
            TCRetargetImGui(bytes.bindMemory(to:UInt8.self).baseAddress,input.count,&pointer,&size)
        }
        guard rc == 0, let pointer, size == input.count else { throw TCConversionFailure.unsupported }
        defer { TCConverterFree(pointer) }
        return Data(bytes:pointer,count:size)
    }
    // Only this verified depot profile has the pinned 1.92.6 public C++ API.
    // Other manifests retain their original UI imports. Parsing exports never
    // loads or executes a downloaded library.
    static func supportsViewport(manifest: UInt64, engine: Data) throws -> Bool {
        guard manifest == 2610613588877235445 else { return false }
        let required: Set<String> = ["_igBegin","_igBeginPopupModal","_igSetNextWindowPos",
            "__ZN5ImGui10GetVersionEv","__ZN5ImGui17GetCurrentContextEv",
            "__ZN5ImGui13GetFrameCountEv","__ZN5ImGui15GetMainViewportEv",
            "__ZN5ImGui12GetWindowPosEv","__ZN5ImGui13GetWindowSizeEv",
            "__ZN5ImGui16SetNextWindowPosERK6ImVec2iS2_"]
        let exports = Set(try TCConversionMetadata.read(engine,exportsOnly:true).exports)
        guard required.isSubset(of:exports) else { throw TCConversionFailure.unsupported }
        return true
    }
    static func write(_ output: Data, folder: Int32, name: String) throws {
        let temporary = name+".new", size = output.count
        let fd = TCInstallFile(folder,temporary,UInt64(size))
        guard fd >= 0 else { throw TCConversionFailure.io }; defer { Darwin.close(fd) }
        try output.withUnsafeBytes { bytes in
            var done = 0
            while done < size {
                try Task.checkCancellation()
                let n = Darwin.pwrite(fd,bytes.baseAddress!.advanced(by:done),size-done,off_t(done))
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { throw TCConversionFailure.io }; done += n
            }
        }
        guard fsync(fd) == 0, renameat(folder,temporary,folder,name) == 0, fsync(folder) == 0 else { throw TCConversionFailure.io }
    }
    static func read(_ root: Int32, _ path: String, maximum: Int) throws -> Data {
        var size: UInt64 = 0
        let fd = TCInstallReadFile(root,path,UInt64(maximum),&size)
        guard fd >= 0, size <= UInt64(maximum) else { throw TCConversionFailure.io }
        defer { Darwin.close(fd) }
        var data = Data(count:Int(size))
        try data.withUnsafeMutableBytes { (buffer:UnsafeMutableRawBufferPointer) in
            var done = 0
            while done < Int(size) {
                try Task.checkCancellation()
                let count = Darwin.pread(fd,buffer.baseAddress!.advanced(by:done),Int(size)-done,off_t(done))
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { throw TCConversionFailure.io }; done += count
            }
        }
        var info = stat()
        guard fstat(fd,&info) == 0, info.st_size == off_t(size) else { throw TCConversionFailure.io }
        return data
    }
    static func run(support: URL, manifest: UInt64, adapter: Data, documents: URL, bundle: URL, package: Bool) throws -> Result {
        let root = TCInstallOpenRoot(support.resolvingSymlinksInPath().path)
        guard root >= 0 else { throw TCConversionFailure.io }; defer { Darwin.close(root) }
        let name = "depot-1444482-\(manifest)"
        let stage = TCInstallDirectory(root,"TCDownloads/"+name,0)
        guard stage >= 0 else { throw TCConversionFailure.io }; defer { Darwin.close(stage) }
        let receipt = try JSONDecoder().decode(SteamInstallReceipt.self,from:read(stage,"receipt.json",maximum:2*1024*1024))
        guard receipt.schema == 1, receipt.appID == 1444480, receipt.depotID == 1444482,
              receipt.manifestID == String(manifest), receipt.entries.count <= 20000 else { throw TCConversionFailure.invalid }
        let suffix = "/Contents/MacOS/compile.dylib"
        let matches = receipt.entries.filter { $0.flags & 0x240 == 0 && $0.path.hasSuffix(suffix) }
        guard matches.count == 1, let compile = matches.first else { throw TCConversionFailure.invalid }
        let prefix = String(compile.path.dropLast("compile.dylib".count))
        let payload = TCInstallDirectory(stage,"payload",0)
        guard payload >= 0 else { throw TCConversionFailure.io }; defer { Darwin.close(payload) }
        // A fresh job folder leaves previous conversions and the working app intact.
        // Only the final receipt denotes a complete four-image metadata conversion.
        let folder = TCInstallDirectory(root,"TCConversions/"+name+"/"+UUID().uuidString,1)
        guard folder >= 0 else { throw TCConversionFailure.io }; defer { Darwin.close(folder) }
        var images: [Image] = [], compileSource = "", compileOutput = "", compileSize = 0
        for image in TCConversionPaths.images {
            try Task.checkCancellation()
            let entries = receipt.entries.filter { $0.flags & 0x240 == 0 && $0.path == prefix+image }
            guard entries.count == 1, let entry = entries.first, entry.size <= 128*1024*1024,
                  entry.sha1.count == 20 else { throw TCConversionFailure.invalid }
            let source = try read(payload,entry.path,maximum:128*1024*1024)
            guard UInt64(source.count) == entry.size, Data(Insecure.SHA1.hash(data:source)) == entry.sha1 else { throw TCConversionFailure.invalid }
            var input = try TCMachOInput.arm64(source)
            if image == "Turing Complete" || image == "compile.dylib" {
                input = try converted(input,adapter:adapter,name:image)
                try write(input,folder:folder,name:image+".adapter.unsigned")
                if image == "compile.dylib" { compileSource = hex(source); compileOutput = hex(input); compileSize = input.count }
            }
            var output = try converted(input,name:image)
            if image == "Turing Complete" { output = try audio(output) }
            try write(output,folder:folder,name:image+".ios.unsigned")
            images.append(Image(name:image,source_sha256:hex(source),output_sha256:hex(output),output_bytes:output.count))
        }
        let engine = try read(folder,"game_engine.dylib.ios.unsigned",maximum:128*1024*1024)
        if try supportsViewport(manifest:manifest,engine:engine) {
            let mainName = "Turing Complete.ios.unsigned"
            let output = try viewport(read(folder,mainName,maximum:128*1024*1024))
            try write(output,folder:folder,name:mainName)
            guard let index = images.firstIndex(where: { $0.name == "Turing Complete" }) else { throw TCConversionFailure.invalid }
            images[index] = Image(name:images[index].name,source_sha256:images[index].source_sha256,
                output_sha256:hex(output),output_bytes:output.count)
        }
        try write(JSONEncoder().encode(images),folder:folder,name:"images.json")
        let archive: TCPhonePackage.Result?
        if package {
            archive = try TCPhonePackage.run(payload:payload,conversion:folder,receipt:receipt,
                macPrefix:prefix,images:images,documents:documents,bundle:bundle)
        } else { archive = nil }
        return Result(source:compileSource,output:compileOutput,size:compileSize,images:images,package:archive)
    }
}

@MainActor enum TCConversionProbe {
    private static var task: Task<Void,Never>?
    static func start() -> Bool {
        let env = ProcessInfo.processInfo.environment
        guard env["TCI_LOCAL_CONTROL"] == "1", env["TCI_CONVERTER_PROBE"] == "1",
              task == nil, !TCCloudModel.shared.busy else { return false }
        let documents = FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0]
        let support = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
        guard let data = try? Data(contentsOf:documents.appendingPathComponent("TCConversion-selection.json")), data.count <= 4096,
              let config = (try? JSONSerialization.jsonObject(with:data)) as? [String:Any],
              let text = config["manifest_id"] as? String, text.utf8.count <= 20, let manifest = UInt64(text), manifest > 0,
              let nonce = config["nonce"] as? String, UUID(uuidString:nonce) != nil,
              let url = Bundle(for:TCConversionAnchor.self).url(forResource:"trampoline",withExtension:"o"),
              let adapter = try? Data(contentsOf:url), adapter.count <= 128*1024 else { return false }
        func status(_ fields:[String:Any]) {
            var value = fields; value["schema"] = 1; value["nonce"] = nonce
            if let data = try? JSONSerialization.data(withJSONObject:value,options:.sortedKeys) {
                try? data.write(to:documents.appendingPathComponent("TCConversion-status.json"),options:.atomic)
            }
        }
        let package = config["package_ipa"] as? Bool == true, bundle = Bundle.main.bundleURL
        status(["phase":"starting","success":false])
        task = Task {
            defer { task = nil }
            do {
                let result = try await Task.detached { try TCConversionJob.run(support:support,manifest:manifest,adapter:adapter,documents:documents,bundle:bundle,package:package) }.value
                var fields: [String:Any] = ["phase":"prepared","success":true,"source_sha256":result.source,
                    "output_sha256":result.output,"output_bytes":result.size,"unsigned_data_only":true,
                    "ios_images":try JSONSerialization.jsonObject(with:JSONEncoder().encode(result.images)),
                    "ios_metadata_conversion_complete":true,"dependency_resolution_verified":result.package != nil,
                    "ipa_packaged":result.package != nil,"converted_app_playability_verified":false]
                if let archive = result.package {
                    fields["ipa_file"] = archive.file; fields["ipa_sha256"] = archive.sha256; fields["ipa_bytes"] = archive.bytes
                    fields["resource_files"] = archive.resources; fields["resolved_libraries"] = archive.libraries; fields["checked_imports"] = archive.imports
                }
                status(fields)
            } catch {
                var code:String
                switch error {
                case TCConversionValidation.Invalid.format: code="metadata_format"
                case TCConversionValidation.Invalid.dependency: code="dependency"
                case TCConversionValidation.Invalid.symbol: code="import_symbol"
                case TCPhonePackage.Invalid.source: code="package_source"
                case TCPhonePackage.Invalid.resource: code="package_resources"
                case TCPhonePackage.Invalid.io: code="package_io"
                case TCPhonePackage.Invalid.space: code="package_space"
                case TCStoredZIP.Invalid.path: code="zip_path"
                case TCStoredZIP.Invalid.duplicate: code="zip_duplicate"
                case TCStoredZIP.Invalid.limit: code="zip_limit"
                case TCStoredZIP.Invalid.state: code="zip_state"
                case TCStoredZIP.Invalid.io: code="zip_io"
                default: code="conversion_or_integrity"
                }
                var fields:[String:Any]=["phase":"failed","success":false,"reason":"Selected staged source failed conversion or integrity checks. Working game and downloaded source are preserved."]
                if let detail=error as? TCConversionValidation.Failure {
                    code=detail.category.rawValue
                    // App-private metadata diagnostic only; never tokens,
                    // transfer URLs, account details or downloaded code bytes.
                    fields["diagnostic_stage"]=detail.stage;fields["diagnostic_subject"]=detail.subject
                }
                fields["error_code"]=code;status(fields)
            }
        }
        return true
    }
}
