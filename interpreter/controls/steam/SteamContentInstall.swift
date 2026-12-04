// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662. Private app-sandbox staging; no binary conversion.
import Foundation
import CryptoKit
import Darwin

enum SteamInstallError: LocalizedError {
    case io(String,Int32),invalid(String)
    var errorDescription:String? {
        switch self {
        case .io(let operation,let code):return "The download could not \(operation) (code \(code)). Its staging files are preserved."
        case .invalid(let message):return message
        }
    }
}

struct SteamInstallReceipt: Codable {
    struct Entry:Codable {
        let path:String,size:UInt64,flags:UInt32,sha1:Data,link:String?
    }
    let schema:Int,appID:UInt32,depotID:UInt32,manifestID:String
    let entries:[Entry]
}
struct SteamInstallProgress:Sendable {
    var verifiedFiles=0,totalFiles=0,networkChunks=0,localChunks=0
    var verifiedBytes:UInt64=0,totalBytes:UInt64=0
}

private actor SteamStagedFile {
    private var fd:Int32
    init(fd:Int32) { self.fd=fd }
    deinit { if fd>=0 { Darwin.close(fd) } }
    func close() { if fd>=0 { Darwin.close(fd);fd = -1 } }
    private func read(offset:UInt64,count:Int) throws -> Data {
        guard fd>=0,count>=0,count<=64*1024*1024,offset<=UInt64(Int64.max)-UInt64(count) else { throw SteamError.invalidMessage }
        if count==0 { return Data() }
        var result=Data(count:count)
        try result.withUnsafeMutableBytes { (buffer:UnsafeMutableRawBufferPointer) in
            var done=0
            while done<count {
                try Task.checkCancellation()
                let size=Darwin.pread(fd,buffer.baseAddress!.advanced(by:done),count-done,off_t(offset)+off_t(done))
                if size<0 && errno==EINTR { continue }
                guard size>0 else { throw SteamInstallError.io("read staged bytes",size<0 ? errno : EIO) }
                done+=size
            }
        }
        return result
    }
    func matches(_ chunk:DepotManifest.ChunkEntry) throws -> Bool {
        let bytes=try read(offset:chunk.offset,count:Int(chunk.uncompressedSize))
        return (try? SteamChunkDecoder.verifyPlaintext(bytes,expectedSize:Int(chunk.uncompressedSize),sha1:chunk.sha,adler:chunk.crc)) != nil
    }
    func matchesWhole(_ entry:DepotManifest.FileEntry) throws -> Bool {
        guard fd>=0 else { throw SteamError.invalidMessage }
        var info=stat();guard fstat(fd,&info)==0 else { throw SteamInstallError.io("inspect staged bytes",errno) }
        guard info.st_size>=0,UInt64(info.st_size)==entry.size else { return false }
        if entry.size==0 && entry.contentSHA1.isEmpty { return true }
        guard entry.contentSHA1.count==20 else { throw SteamError.invalidMessage }
        var hash=Insecure.SHA1(),offset:UInt64=0
        while offset<entry.size {
            try Task.checkCancellation()
            let amount=Int(min(UInt64(1024*1024),entry.size-offset))
            hash.update(data:try read(offset:offset,count:amount));offset+=UInt64(amount)
        }
        return Data(hash.finalize())==entry.contentSHA1
    }
    func write(_ bytes:Data,offset:UInt64,fileSize:UInt64) throws {
        guard fd>=0,offset<=fileSize,UInt64(bytes.count)<=fileSize-offset,fileSize<=UInt64(Int64.max) else { throw SteamError.invalidMessage }
        try bytes.withUnsafeBytes { (buffer:UnsafeRawBufferPointer) in
            var done=0
            while done<bytes.count {
                try Task.checkCancellation()
                let size=Darwin.pwrite(fd,buffer.baseAddress!.advanced(by:done),bytes.count-done,off_t(offset)+off_t(done))
                if size<0 && errno==EINTR { continue }
                guard size>0 else { throw SteamInstallError.io("write staged bytes",size<0 ? errno : EIO) }
                done+=size
            }
        }
    }
    func finish(executable:Bool) throws {
        guard fd>=0,fsync(fd)==0,fchmod(fd,executable ? 0o755 : 0o644)==0 else { throw SteamInstallError.io("finish a staged file",errno) }
        close()
    }
}

private actor SteamStagedTree {
    private struct Identity:Hashable { let device:UInt64,inode:UInt64 }
    private let payload:Int32,stage:Int32
    private var identities:[Identity:String]=[:],paths:[String:Identity]=[:]
    let payloadURL:URL
    init(support:URL,depot:UInt32,manifest:UInt64) throws {
        try FileManager.default.createDirectory(at:support,withIntermediateDirectories:true)
        let base=TCInstallOpenRoot(support.resolvingSymlinksInPath().path)
        guard base>=0 else { throw SteamInstallError.io("open the download cache",errno) }
        defer { Darwin.close(base) }
        let cache=TCInstallDirectory(base,"TCDownloads",1)
        guard cache>=0 else { throw SteamInstallError.io("create the download cache",errno) }
        defer { Darwin.close(cache) }
        let name="depot-\(depot)-\(manifest)"
        let directory=TCInstallDirectory(cache,name,1)
        guard directory>=0 else { throw SteamInstallError.io("open the staging directory",errno) }
        let files=TCInstallDirectory(directory,"payload",1)
        guard files>=0 else { let code=errno;Darwin.close(directory);throw SteamInstallError.io("open the staged tree",code) }
        stage=directory;payload=files
        payloadURL=support.appendingPathComponent("TCDownloads").appendingPathComponent(name).appendingPathComponent("payload")
    }
    deinit { Darwin.close(payload);Darwin.close(stage) }
    func invalidateReady() throws {
        if renameat(stage,"receipt.json",stage,"receipt-previous.json") != 0 && errno != ENOENT {
            throw SteamInstallError.io("archive the prior install record",errno)
        }
    }
    private func remember(_ path:String,fd:Int32) throws {
        var device:UInt64=0,inode:UInt64=0
        guard TCInstallIdentity(fd,&device,&inode)==0 else { throw SteamInstallError.io("inspect staged identity",errno) }
        let id=Identity(device:device,inode:inode)
        guard identities[id]==nil || identities[id]==path,paths[path]==nil || paths[path]==id else {
            throw SteamInstallError.invalid("The game paths collide or the staged tree changed. The working game is preserved.")
        }
        identities[id]=path;paths[path]=id
    }
    func preflight(_ files:[DepotManifest.FileEntry]) throws -> UInt64 {
        var directories=Set(files.filter(\.isDirectory).map(\.filename))
        for file in files {
            var parts=Array(file.filename.split(separator:"/").dropLast())
            while !parts.isEmpty { directories.insert(parts.joined(separator:"/"));parts.removeLast() }
        }
        for path in directories.sorted() {
            try Task.checkCancellation()
            let fd=TCInstallDirectory(payload,path,1)
            guard fd>=0 else { throw SteamInstallError.io("create staged directories",errno) }
            do { try remember(path,fd:fd);Darwin.close(fd) }
            catch { Darwin.close(fd);throw error }
        }
        var allocated:UInt64=0
        for file in files where !file.isDirectory && !file.isSymlink {
            try Task.checkCancellation()
            let fd=TCInstallFile(payload,file.filename,file.size)
            guard fd>=0 else { throw SteamInstallError.io("prepare a staged file",errno) }
            do {
                try remember(file.filename,fd:fd)
                var info=stat()
                guard fstat(fd,&info)==0 else { throw SteamInstallError.io("inspect cached allocation",errno) }
                if info.st_blocks>0 { allocated+=min(file.size,min(UInt64(info.st_blocks),UInt64.max/512)*512) }
                Darwin.close(fd)
            }
            catch { Darwin.close(fd);throw error }
        }
        return allocated
    }
    func file(_ entry:DepotManifest.FileEntry) throws -> SteamStagedFile {
        let fd=TCInstallFile(payload,entry.filename,entry.size)
        guard fd>=0 else { throw SteamInstallError.io("open a staged file",errno) }
        do { try remember(entry.filename,fd:fd);return SteamStagedFile(fd:fd) }
        catch { Darwin.close(fd);throw error }
    }
    func complete(_ manifest:DepotManifest) async throws {
        // Recheck every complete file after all workers finish. A local mutation
        // cannot turn a past per-file success into a ready install receipt.
        for entry in manifest.files where !entry.isDirectory && !entry.isSymlink {
            let handle=try file(entry)
            do {
                guard try await handle.matchesWhole(entry) else { throw SteamError.checksumMismatch }
                await handle.close()
            } catch { await handle.close();throw error }
        }
        try DepotManifest.validateTree(manifest.files)
        for entry in manifest.files where entry.isSymlink {
            try Task.checkCancellation()
            guard let target=entry.linkTarget,TCInstallLink(payload,entry.filename,target)==0 else { throw SteamInstallError.io("create a validated game link",errno) }
        }
        let receipt=SteamInstallReceipt(schema:1,appID:1444480,depotID:manifest.depotID,manifestID:String(manifest.manifestGID),
            entries:manifest.files.map { .init(path:$0.filename,size:$0.size,flags:$0.flags,sha1:$0.contentSHA1,link:$0.linkTarget) })
        let bytes=try JSONEncoder().encode(receipt)
        guard bytes.count<=2*1024*1024 else { throw SteamInstallError.invalid("The install record exceeds this version's limit.") }
        let fd=TCInstallFile(stage,"receipt-new.json",UInt64(bytes.count))
        guard fd>=0 else { throw SteamInstallError.io("prepare the install record",errno) }
        let record=SteamStagedFile(fd:fd)
        do { try await record.write(bytes,offset:0,fileSize:UInt64(bytes.count));try await record.finish(executable:false) }
        catch { await record.close();throw error }
        guard renameat(stage,"receipt-new.json",stage,"receipt.json")==0 else { throw SteamInstallError.io("publish the install record",errno) }
    }
}

@MainActor final class SteamContentInstall {
    private struct Completed:Sendable { let bytes:UInt64,network:Int,local:Int }
    private static func process(_ entry:DepotManifest.FileEntry,tree:SteamStagedTree,
        plan:SteamDownloadedManifest,download:SteamContentDownload) async throws -> Completed {
        try Task.checkCancellation()
        try download.validate(plan)
        let file=try await tree.file(entry)
        do {
            if try await file.matchesWhole(entry) {
                try download.validate(plan)
                try await file.finish(executable:entry.isExecutable)
                return Completed(bytes:entry.size,network:0,local:entry.chunks.count)
            }
            var network=0,local=0
            for chunk in entry.chunks {
                try Task.checkCancellation()
                if try await file.matches(chunk) { local+=1;continue }
                let bytes=try await download.chunk(chunk,from:plan)
                try await file.write(bytes,offset:chunk.offset,fileSize:entry.size);network+=1
            }
            guard try await file.matchesWhole(entry) else { throw SteamError.checksumMismatch }
            try download.validate(plan)
            try await file.finish(executable:entry.isExecutable)
            return Completed(bytes:entry.size,network:network,local:local)
        } catch { await file.close();throw error }
    }
    static func prepare(_ plan:SteamDownloadedManifest,download:SteamContentDownload,support:URL,
                        progress:(SteamInstallProgress)->Void) async throws -> URL {
        let manifest=plan.manifest
        try download.validate(plan)
        let activity=download.beginActivity()
        defer { download.endActivity(activity) }
        try DepotManifest.validateTree(manifest.files)
        guard manifest.totalUncompressedSize<=2*1024*1024*1024,
              manifest.files.flatMap(\.chunks).allSatisfy({ $0.uncompressedSize<=4*1024*1024 }) else {
            throw SteamInstallError.invalid("This game version exceeds the current install limits.")
        }
        try FileManager.default.createDirectory(at:support,withIntermediateDirectories:true)
        let disk=try FileManager.default.attributesOfFileSystem(forPath:support.path)
        let free=(disk[.systemFreeSize] as? NSNumber)?.uint64Value ?? 0
        let headroom:UInt64=128*1024*1024
        guard free>=headroom else {
            throw SteamError.insufficientDiskSpace(needed:headroom,available:free)
        }
        let tree=try SteamStagedTree(support:support,depot:manifest.depotID,manifest:manifest.manifestGID)
        try await tree.invalidateReady()
        let allocated=try await tree.preflight(manifest.files)
        let needed=(manifest.totalUncompressedSize>allocated ? manifest.totalUncompressedSize-allocated : 0)+headroom
        guard free>=needed else { throw SteamError.insufficientDiskSpace(needed:needed,available:free) }
        let files=manifest.files.filter { !$0.isDirectory && !$0.isSymlink }
        var state=SteamInstallProgress();state.totalFiles=files.count;state.totalBytes=manifest.totalUncompressedSize
        progress(state)
        try await withThrowingTaskGroup(of:Completed.self) { group in
            var index=0
            for _ in 0..<2 {
                if index<files.count {
                    let entry=files[index];index+=1
                    group.addTask { try await process(entry,tree:tree,plan:plan,download:download) }
                }
            }
            while let completed=try await group.next() {
                state.verifiedFiles+=1;state.verifiedBytes+=completed.bytes
                state.networkChunks+=completed.network;state.localChunks+=completed.local
                progress(state)
                if index<files.count {
                    let entry=files[index];index+=1
                    group.addTask { try await process(entry,tree:tree,plan:plan,download:download) }
                }
            }
        }
        try Task.checkCancellation()
        try download.validate(plan)
        try await tree.complete(manifest)
        try download.validate(plan)
        return await tree.payloadURL
    }
}
