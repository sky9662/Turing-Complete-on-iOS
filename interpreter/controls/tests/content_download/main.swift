// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662. No actual Steam/account/network input.
import Foundation

private final class FixtureProtocol: URLProtocol,@unchecked Sendable {
    struct Reply { var status=200;var body=Data();var length:Int?;var redirect:URL?;var error:NSError? }
    static let lock=NSLock()
    private static var replies:[Reply]=[],seen:[URL]=[]
    static func configure(_ values:[Reply]) { lock.lock();replies=values;seen=[];lock.unlock() }
    static func requests()->[URL] { lock.lock();defer{lock.unlock()};return seen }
    override class func canInit(with request:URLRequest)->Bool { true }
    override class func canonicalRequest(for request:URLRequest)->URLRequest { request }
    override func startLoading() {
        Self.lock.lock();Self.seen.append(request.url!)
        precondition(!Self.replies.isEmpty,"Unexpected HTTP request")
        let value=Self.replies.removeFirst();Self.lock.unlock()
        if let error=value.error { client?.urlProtocol(self,didFailWithError:error);return }
        let headers=value.length.map { ["Content-Length":String($0)] } ?? [:]
        let response=HTTPURLResponse(url:request.url!,statusCode:value.status,httpVersion:"HTTP/1.1",headerFields:headers)!
        if let redirect=value.redirect {
            client?.urlProtocol(self,wasRedirectedTo:URLRequest(url:redirect),redirectResponse:response)
            client?.urlProtocolDidFinishLoading(self);return
        }
        client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
        if !value.body.isEmpty { client?.urlProtocol(self,didLoad:value.body) }
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@MainActor private final class Session:SteamCMSession {
    var steamID:UInt64=1,cellID:UInt32=1,calls:[String]=[]
    var onToken:(()->Void)?
    func ensureConnected() async throws { calls.append("connect") }
    func awaitLicenseList(timeout:TimeInterval) async throws -> [UInt32] { preconditionFailure() }
    func sendAndWaitPICS(eMsg:EMsg,body:Data,timeout:TimeInterval) async throws -> [SteamMessageCodec.IncomingMessage] { preconditionFailure() }
    func sendAndWait(eMsg:EMsg,body:Data,responseEMsg:EMsg,timeout:TimeInterval) async throws -> SteamMessageCodec.IncomingMessage {
        calls.append("key")
        var encoder=ProtobufEncoder();encoder.writeUInt32(fieldNumber:1,value:1)
        encoder.writeUInt32(fieldNumber:2,value:42);encoder.writeBytes(fieldNumber:3,value:Data((0..<32).map {UInt8($0)}))
        return .init(eMsg:.clientGetDepotDecryptionKeyResponse,rawEMsg:5439,isProtobuf:true,header:CMsgProtoBufHeader(),body:encoder.data)
    }
    func callServiceMethod(method:SteamServiceMethod,body:Data,timeout:TimeInterval) async throws -> Data { preconditionFailure() }
    func callServiceMethodWithResult(method:SteamServiceMethod,body:Data,timeout:TimeInterval) async throws -> (eresult:Int32,body:Data) {
        var encoder=ProtobufEncoder()
        if method == .getManifestRequestCode { calls.append("code");encoder.writeUInt64(fieldNumber:1,value:123) }
        else { precondition(method == .getCDNAuthToken);calls.append("token");onToken?();encoder.writeString(fieldNumber:1,value:"?auth=fixture-token") }
        return(1,encoder.data)
    }
}

@MainActor func exercise() async throws {
    var checks=0
    func check(_ value:Bool,_ message:String) { precondition(value,message);checks+=1 }
    func rejects(_ message:String,_ action:() async throws -> Void) async {
        do { try await action();preconditionFailure("Accepted: "+message) } catch { checks+=1 }
    }
    let fixture=try JSONSerialization.jsonObject(with:Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[1]))) as! [String:String]
    func data(_ key:String)->Data { Data(base64Encoded:fixture[key]!)! }
    let raw=data("raw"),zip=data("zip"),encrypted=data("encrypted"),plain=data("plaintext")
    let host=try SteamContentHost("cache.steamcontent.com"),selection=SteamDepotSelection(depotID:42,manifestID:99)
    let config=URLSessionConfiguration.ephemeral;config.protocolClasses=[FixtureProtocol.self]
    let http=SteamContentHTTP(configuration:config)
    let url=URL(string:"https://cache.steamcontent.com/depot/42/chunk/fixture?auth=fixture-secret")!
    FixtureProtocol.configure([.init(body:Data([1,2,3]),length:3)])
    check(try await http.get(url,maximumBytes:3) == Data([1,2,3]),"actual bounded URLSession stream")
    FixtureProtocol.configure([.init(body:Data([1,2,3]))])
    check(try await http.get(url,maximumBytes:3).count == 3,"unknown content length")
    for reply in [FixtureProtocol.Reply(body:Data([1,2,3]),length:100),.init(body:Data([1,2,3])),.init(status:403,body:Data([1]))] {
        FixtureProtocol.configure([reply]);await rejects("stream/header/status bound") { _ = try await http.get(url,maximumBytes:2) }
    }
    let leak=NSError(domain:NSURLErrorDomain,code:-1009,userInfo:[NSLocalizedDescriptionKey:url.absoluteString,NSURLErrorFailingURLErrorKey:url])
    FixtureProtocol.configure([.init(error:leak)])
    do { _ = try await http.get(url,maximumBytes:3);preconditionFailure() }
    catch { check(!error.localizedDescription.contains("fixture-secret") && !error.localizedDescription.contains("https://"),"network error does not expose signed URL") }
    FixtureProtocol.configure([.init(status:302,redirect:URL(string:"https://evil.example/depot/42")!)])
    await rejects("redirect refused") { _ = try await http.get(url,maximumBytes:3) }
    check(FixtureProtocol.requests().count == 1,"redirect never receives auth URL/request")
    for invalid in ["http://cache.steamcontent.com/depot/42","https://evil.example/depot/42","https://cache.steamcontent.com:443/depot/42","https://cache.steamcontent.com/depot/42#fragment","https://cache.steamcontent.com/other"] {
        FixtureProtocol.configure([]);await rejects("HTTP endpoint") { _ = try await http.get(URL(string:invalid)!,maximumBytes:3) }
        check(FixtureProtocol.requests().isEmpty,"invalid endpoint never starts a request")
    }
    for maximum in [0,64*1024*1024+65537] {
        FixtureProtocol.configure([]);await rejects("maximum bound") { _ = try await http.get(url,maximumBytes:maximum) }
    }
    FixtureProtocol.configure([])
    let cancelled=Task { @MainActor in
        withUnsafeCurrentTask { $0?.cancel() };return try await http.get(url,maximumBytes:3)
    }
    do { _ = try await cancelled.value;preconditionFailure() } catch is CancellationError { checks+=1 }
    check(FixtureProtocol.requests().isEmpty,"cancel before HTTP sends no request")
    check(try SteamManifestPayload.unpack(zip) == raw,"real ZIP CRC/decompression")
    check(try SteamManifestPayload.unpack(raw) == raw,"raw modern manifest")
    var corrupt=zip;corrupt[14] ^= 1
    await rejects("manifest ZIP CRC") { _ = try SteamManifestPayload.unpack(corrupt) }
    var descriptor=zip;descriptor[6] |= 8
    await rejects("unknown manifest ZIP size") { _ = try SteamManifestPayload.unpack(descriptor) }
    var huge=zip;for offset in 22..<26 { huge[offset]=255 }
    await rejects("ZIP allocation limit") { _ = try SteamManifestPayload.unpack(huge) }
    await rejects("truncated manifest ZIP") { _ = try SteamManifestPayload.unpack(zip.prefix(20)) }

    let session=Session(),download=SteamContentDownload(session:session,http:http)
    FixtureProtocol.configure([.init(body:zip),.init(body:encrypted)])
    let manifest=try await download.manifest(selection,host:host)
    check(manifest.manifest.files.count == 1,"download to parsed identity")
    let chunk=manifest.manifest.files[0].chunks[0]
    check(try await download.chunk(chunk,from:manifest) == plain,"CM key + manifest ZIP + AES + zstd + SHA1/Adler pipeline")
    check(session.calls == ["connect","key","code"],"no CDN auth request when none needed")
    FixtureProtocol.configure([.init(status:403),.init(body:raw)])
    _ = try await download.manifest(selection,host:host)
    let requests=FixtureProtocol.requests()
    check(requests.count == 2 && requests[0].query == nil && requests[1].query == "auth=fixture-token","one normal authorization refresh")
    FixtureProtocol.configure([.init(status:403),.init(status:403)])
    await rejects("repeat refusal is terminal") { _ = try await download.manifest(selection,host:host) }
    check(FixtureProtocol.requests().count == 2,"no unbounded retry or HTTP downgrade")
    FixtureProtocol.configure([.init(status:429)])
    await rejects("rate limit") { _ = try await download.manifest(selection,host:host) }
    check(FixtureProtocol.requests().count == 1,"rate limit is not retried")
    FixtureProtocol.configure([]);session.steamID=2
    await rejects("account changed") { _ = try await download.chunk(chunk,from:manifest) }
    check(FixtureProtocol.requests().isEmpty,"changed account never fetches old chunk")
    session.steamID=1
    let unknown=DepotManifest.ChunkEntry(sha:Data(count:20),crc:0,offset:0,compressedSize:32,uncompressedSize:1)
    await rejects("unlisted chunk") { _ = try await download.chunk(unknown,from:manifest) }
    check(FixtureProtocol.requests().isEmpty,"only chunks from selected manifest")
    FixtureProtocol.configure([.init(body:Data(repeating:0,count:encrypted.count))])
    await rejects("corrupt encrypted chunk") { _ = try await download.chunk(chunk,from:manifest) }
    print("Steam content download: \(checks) offline URLSession bounds, redirects, cancellation, sanitized errors, manifest and verified-chunk pipeline checks PASS; URLProtocol intercepts all requests")
}
try await exercise()
