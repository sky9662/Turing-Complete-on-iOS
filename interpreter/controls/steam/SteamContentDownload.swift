// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright 2026 sky9662. Madeira Converter Exception: LICENSE-EXCEPTION.md.
// Independently authored bounded transport/in-memory integration. Wire/path
// references: pinned BCD DepotDownloader.swift and Steam content-service proto.
import Foundation

private final class SteamContentNoRedirect: NSObject,URLSessionTaskDelegate,@unchecked Sendable {
    func urlSession(_ session:URLSession,task:URLSessionTask,
        willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,
        completionHandler:@escaping (URLRequest?)->Void) { completionHandler(nil) }
}

// Reuse ephemeral connections; cancel only the completed/failed request stream.
// No cookies, credentials, disk cache or token-bearing logs.
final class SteamContentHTTP: SteamContentHTTPTransport,@unchecked Sendable {
    private let session:URLSession
    init(configuration:URLSessionConfiguration = .ephemeral) {
        let settings=configuration.copy() as! URLSessionConfiguration
        settings.urlCache=nil;settings.httpCookieStorage=nil;settings.urlCredentialStorage=nil
        settings.httpShouldSetCookies=false;settings.requestCachePolicy = .reloadIgnoringLocalCacheData
        settings.timeoutIntervalForRequest=30;settings.timeoutIntervalForResource=120
        settings.httpMaximumConnectionsPerHost=4
        session=URLSession(configuration:settings)
    }
    deinit { session.invalidateAndCancel() }
    func get(_ url:URL,maximumBytes:Int) async throws -> Data {
        try Task.checkCancellation()
        guard maximumBytes > 0,maximumBytes <= 64*1024*1024+65536,
              url.scheme == "https",url.port == nil,url.user == nil,url.password == nil,
              url.fragment == nil,url.path.hasPrefix("/depot/"),let host=url.host,
              (try? SteamContentHost(host)) != nil else { throw SteamError.invalidMessage }
        var request=URLRequest(url:url);request.setValue("identity",forHTTPHeaderField:"Accept-Encoding")
        do {
            let (bytes,response)=try await session.bytes(for:request,delegate:SteamContentNoRedirect())
            defer { bytes.task.cancel() }
            guard let http=response as? HTTPURLResponse else { throw SteamError.invalidMessage }
            guard http.statusCode == 200 else { throw SteamError.contentHTTP(http.statusCode) }
            guard response.expectedContentLength <= Int64(maximumBytes) else { throw SteamError.invalidMessage }
            var output=Data()
            output.reserveCapacity(min(maximumBytes,256*1024))
            for try await byte in bytes {
                guard output.count < maximumBytes else { throw SteamError.invalidMessage }
                output.append(byte)
                if output.count & 0x3fff == 0 { try Task.checkCancellation() }
            }
            try Task.checkCancellation()
            let encoding=http.value(forHTTPHeaderField:"Content-Encoding")?.lowercased()
            if response.expectedContentLength >= 0 && (encoding == nil || encoding == "identity") {
                guard Int64(output.count) == response.expectedContentLength else { throw SteamError.invalidMessage }
            }
            return output
        } catch is CancellationError { throw CancellationError() }
        catch let error as SteamError { throw error }
        catch {
            if Task.isCancelled { throw CancellationError() }
            let error=error as NSError
            throw SteamError.transportFailed(domain:error.domain == NSURLErrorDomain ? "network" : "transport",code:error.code)
        }
    }
}

struct SteamDownloadedManifest {
    let authorization:SteamAuthorizedDepot
    let host:SteamContentHost
    let manifest:DepotManifest
    let cdn:SteamCDNAuthorization?
}

enum SteamManifestPayload {
    /// Steam's normal manifest ZIP uses a sized first local entry. We decode
    /// only its bytes, never its filename or an install path. Unsupported
    /// descriptor/zip64 layouts fail rather than guess an allocation size.
    static func unpack(_ input:Data) throws -> Data {
        guard input.count <= DepotManifest.maximumBytes+65536 else { throw SteamError.invalidMessage }
        guard input.starts(with:[0x50,0x4b,3,4]) else { return input }
        let data=Array(input)
        guard data.count >= 30 else { throw SteamError.invalidMessage }
        func word(_ offset:Int)->UInt32 {
            UInt32(data[offset]) | UInt32(data[offset+1])<<8 | UInt32(data[offset+2])<<16 | UInt32(data[offset+3])<<24
        }
        let flags=UInt16(data[6]) | UInt16(data[7])<<8,size=Int(word(22))
        guard flags & 8 == 0,size > 0,size <= DepotManifest.maximumBytes else { throw SteamError.invalidMessage }
        var result=Data(count:size)
        let rc=input.withUnsafeBytes { source in
            result.withUnsafeMutableBytes { destination in
                TCSteamChunkDecode(source.bindMemory(to:UInt8.self).baseAddress,input.count,
                    destination.bindMemory(to:UInt8.self).baseAddress,size)
            }
        }
        guard rc == 0 else { throw SteamError.decompressionFailed }
        return result
    }
}

@MainActor final class SteamContentDownload {
    private let session:any SteamCMSession
    private let authorization:SteamContentAuthorization
    private let http:any SteamContentHTTPTransport
    private let now:()->TimeInterval
    private struct CDNKey:Hashable{let account:UInt64,depot:UInt32,host:String}
    private var tokens:[CDNKey:(value:SteamCDNAuthorization,created:TimeInterval)]=[:]
    init(session:any SteamCMSession,http:any SteamContentHTTPTransport = SteamContentHTTP(),now:@escaping()->TimeInterval={Date().timeIntervalSince1970}) {
        self.session=session;authorization=SteamContentAuthorization(session:session);self.http=http
        self.now=now
    }
    func beginActivity() -> UUID { session.beginContentActivity() }
    func endActivity(_ token:UUID) { session.endContentActivity(token) }
    func validate(_ plan:SteamDownloadedManifest) throws {
        guard plan.authorization.selection.depotID==plan.manifest.depotID,
              plan.authorization.selection.manifestID==plan.manifest.manifestGID else { throw SteamError.invalidMessage }
        try authorization.validate(plan.authorization)
    }
    private func get(_ depot:SteamAuthorizedDepot,host:SteamContentHost,chunk:Data? = nil,
                     maximum:Int) async throws -> (Data,SteamCDNAuthorization?) {
        try authorization.validate(depot)
        let key=CDNKey(account:depot.accountID,depot:depot.selection.depotID,host:host.name),time=now()
        tokens=tokens.filter{time<$0.value.created+300 && time<($0.value.value.expiresAt ?? .greatestFiniteMagnitude)}
        // A token issued during a chunk refresh must be reused by subsequent
        // chunks. Scope it to this account/depot/host and its original expiry.
        let active=tokens[key]?.value
        func url(_ token:SteamCDNAuthorization?) throws -> URL {
            if let chunk { return try host.chunkURL(depotID:depot.selection.depotID,sha1:chunk,authorization:token) }
            return try host.manifestURL(depot,authorization:token)
        }
        do {
            let result=try await http.get(url(active),maximumBytes:maximum)
            try authorization.validate(depot);return(result,active)
        } catch SteamError.contentHTTP(let code) where code == 401 || code == 403 {
            // A single normal CM authorization refresh, never HTTP downgrade or
            // bypass. A second refusal is terminal for this host/request.
            tokens.removeValue(forKey:key)
            let fresh=try await authorization.cdnAuthorization(for:depot,host:host)
            do {
                let result=try await http.get(url(fresh),maximumBytes:maximum)
                try authorization.validate(depot)
                if tokens.count>=64{tokens.removeAll()}
                tokens[key]=(fresh,now());return(result,fresh)
            } catch SteamError.contentHTTP(let repeated) where repeated == 401 || repeated == 403 {
                throw SteamError.contentRefused(repeated)
            }
        }
    }
    func manifest(_ selection:SteamDepotSelection,host:SteamContentHost) async throws -> SteamDownloadedManifest {
        let depot=try await authorization.authorize(selection)
        let (bytes,cdn)=try await get(depot,host:host,maximum:DepotManifest.maximumBytes+4096)
        let payload=try SteamManifestPayload.unpack(bytes)
        let parsed=try DepotManifest.parse(depotID:selection.depotID,manifestGID:selection.manifestID,data:payload,depotKey:depot.key)
        try authorization.validate(depot)
        return SteamDownloadedManifest(authorization:depot,host:host,manifest:parsed,cdn:cdn)
    }
    func chunk(_ chunk:DepotManifest.ChunkEntry,from plan:SteamDownloadedManifest) async throws -> Data {
        try validate(plan)
        guard plan.manifest.files.contains(where: { file in file.chunks.contains(where: {
            $0.sha == chunk.sha && $0.crc == chunk.crc && $0.compressedSize == chunk.compressedSize &&
            $0.uncompressedSize == chunk.uncompressedSize && $0.offset == chunk.offset
        }) }) else { throw SteamError.invalidMessage }
        let (bytes,_)=try await get(plan.authorization,host:plan.host,chunk:chunk.sha,maximum:Int(chunk.compressedSize))
        let result=try SteamChunkDecoder.process(bytes,depotKey:plan.authorization.key,chunk:chunk)
        try authorization.validate(plan.authorization)
        return result
    }
}
