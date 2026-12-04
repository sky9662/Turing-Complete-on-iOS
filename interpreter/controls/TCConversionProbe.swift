// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662. Own-app opt-in; unsigned bytes remain data.
import Foundation
import CryptoKit
import Darwin

private final class TCConversionAnchor: NSObject {}
private enum TCConversionFailure: Error { case invalid, io, unsupported }


private enum TCConversionJob {
    struct Result: Sendable { let source: String, output: String; let size: Int }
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
    static func run(support: URL, manifest: UInt64, adapter: Data) throws -> Result {
        let root = TCInstallOpenRoot(support.resolvingSymlinksInPath().path)
        guard root >= 0 else { throw TCConversionFailure.io }; defer { Darwin.close(root) }
        let name = "depot-1444482-\(manifest)"
        let stage = TCInstallDirectory(root,"TCDownloads/"+name,0)
        guard stage >= 0 else { throw TCConversionFailure.io }; defer { Darwin.close(stage) }
        let receipt = try JSONDecoder().decode(SteamInstallReceipt.self,from:read(stage,"receipt.json",maximum:2*1024*1024))
        guard receipt.schema == 1, receipt.appID == 1444480, receipt.depotID == 1444482,
              receipt.manifestID == String(manifest), receipt.entries.count <= 20000 else { throw TCConversionFailure.invalid }
        let matches = receipt.entries.filter { $0.flags & 0x240 == 0 && $0.path.hasSuffix("/Contents/MacOS/compile.dylib") }
        guard matches.count == 1, let entry = matches.first, entry.size <= 128*1024*1024, entry.sha1.count == 20 else { throw TCConversionFailure.invalid }
        let payload = TCInstallDirectory(stage,"payload",0)
        guard payload >= 0 else { throw TCConversionFailure.io }; defer { Darwin.close(payload) }
        let source = try read(payload,entry.path,maximum:128*1024*1024)
        guard UInt64(source.count) == entry.size, Data(Insecure.SHA1.hash(data:source)) == entry.sha1 else { throw TCConversionFailure.invalid }
        let thin = try TCMachOInput.arm64(source)
        var result: UnsafeMutablePointer<UInt8>?, size = 0
        let rc = thin.withUnsafeBytes { input in
            adapter.withUnsafeBytes { object in
                TCPrepareMachO(input.bindMemory(to:UInt8.self).baseAddress,thin.count,
                    object.bindMemory(to:UInt8.self).baseAddress,adapter.count,&result,&size)
            }
        }
        guard rc == 0, let result, size > 0, size <= 128*1024*1024 else { throw TCConversionFailure.unsupported }
        defer { TCConverterFree(result) }
        try Task.checkCancellation()
        let output = Data(bytes:result,count:size)
        let folder = TCInstallDirectory(root,"TCConversions/"+name,1)
        guard folder >= 0 else { throw TCConversionFailure.io }; defer { Darwin.close(folder) }
        let fd = TCInstallFile(folder,"compile.unsigned.new",UInt64(size))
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
        guard fsync(fd) == 0, renameat(folder,"compile.unsigned.new",folder,"compile.unsigned") == 0,
              fsync(folder) == 0 else { throw TCConversionFailure.io }
        func hex(_ data: Data) -> String { SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined() }
        return Result(source:hex(source),output:hex(output),size:size)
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
        status(["phase":"starting","success":false])
        task = Task {
            defer { task = nil }
            do {
                let result = try await Task.detached { try TCConversionJob.run(support:support,manifest:manifest,adapter:adapter) }.value
                status(["phase":"prepared","success":true,"source_sha256":result.source,
                    "output_sha256":result.output,"output_bytes":result.size,"unsigned_data_only":true,
                    "converted_app_playability_verified":false])
            } catch {
                status(["phase":"failed","success":false,"reason":"Selected staged source failed conversion or integrity checks. Working game and downloaded source are preserved."])
            }
        }
        return true
    }
}
