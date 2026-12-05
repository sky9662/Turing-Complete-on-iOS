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
    var tokenExpiration:UInt32=0
    var onToken:(()->Void)?
    var activities:Set<UUID>=[],activityStarts=0,activityEnds=0
    func beginContentActivity()->UUID {
        let token=UUID();activities.insert(token);activityStarts+=1;return token
    }
    func endContentActivity(_ token:UUID) {
        precondition(activities.remove(token) != nil);activityEnds+=1
    }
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
        else { precondition(method == .getCDNAuthToken);calls.append("token");onToken?();encoder.writeString(fieldNumber:1,value:"?auth=fixture-token");encoder.writeUInt32(fieldNumber:2,value:tokenExpiration) }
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
    var clock:TimeInterval=100
    let cachedSession=Session(),cachedClient=SteamContentDownload(session:cachedSession,http:http,now:{clock})
    FixtureProtocol.configure([.init(body:raw)])
    let cachedPlan=try await cachedClient.manifest(selection,host:host)
    FixtureProtocol.configure([.init(status:403),.init(body:encrypted),.init(body:encrypted)])
    _ = try await cachedClient.chunk(chunk,from:cachedPlan);_ = try await cachedClient.chunk(chunk,from:cachedPlan)
    check(cachedSession.calls.filter{$0=="token"}.count==1,"chunk refresh token is reused, not requested once per chunk")
    check(FixtureProtocol.requests().map(\.query)==[nil,"auth=fixture-token","auth=fixture-token"],"fresh CDN token remains scoped to the same host requests")
    clock=401;FixtureProtocol.configure([.init(status:403),.init(body:encrypted)])
    _ = try await cachedClient.chunk(chunk,from:cachedPlan)
    check(cachedSession.calls.filter{$0=="token"}.count==2 && FixtureProtocol.requests().first?.query==nil,"unknown-expiry token is discarded within five minutes")
    let secondHost=try SteamContentHost("other.steamcontent.com")
    let secondPlan=SteamDownloadedManifest(authorization:cachedPlan.authorization,host:secondHost,manifest:cachedPlan.manifest,cdn:nil)
    FixtureProtocol.configure([.init(body:encrypted)])
    _ = try await cachedClient.chunk(chunk,from:secondPlan)
    check(FixtureProtocol.requests().first?.query==nil,"cached token is never sent to another host")
    cachedSession.steamID=2;FixtureProtocol.configure([])
    await rejects("cached auth cannot survive account replacement"){_ = try await cachedClient.chunk(chunk,from:cachedPlan)}
    check(FixtureProtocol.requests().isEmpty,"changed account sends no old cached token")
    let finiteSession=Session();var finiteClock=Date().timeIntervalSince1970
    finiteSession.tokenExpiration=UInt32(finiteClock)+10
    let finiteClient=SteamContentDownload(session:finiteSession,http:http,now:{finiteClock})
    FixtureProtocol.configure([.init(status:403),.init(body:encrypted)])
    _ = try await finiteClient.chunk(chunk,from:cachedPlan)
    finiteClock=Double(finiteSession.tokenExpiration)+1;finiteSession.tokenExpiration+=100
    FixtureProtocol.configure([.init(status:403),.init(body:encrypted)])
    _ = try await finiteClient.chunk(chunk,from:cachedPlan)
    check(finiteSession.calls.filter{$0=="token"}.count==2 && FixtureProtocol.requests().first?.query==nil,"Steam expiry takes precedence over five-minute cache lifetime")
    let support=URL(fileURLWithPath:CommandLine.arguments[2]).standardizedFileURL
    try FileManager.default.createDirectory(at:support,withIntermediateDirectories:true)
    let working=support.appendingPathComponent("Turing Complete",isDirectory:true)
    try FileManager.default.createDirectory(at:working,withIntermediateDirectories:true)
    let sentinel=working.appendingPathComponent("sentinel")
    try Data("working game is preserved".utf8).write(to:sentinel)
    func entry(_ path:String,flags:UInt32=0,link:String?=nil,empty:Bool=false)->DepotManifest.FileEntry {
        .init(filename:path,size:empty ? 0 : UInt64(plain.count),flags:flags,filenameSHA1:Data(),
            contentSHA1:empty ? Data() : manifest.manifest.files[0].contentSHA1,chunks:empty ? [] : [chunk],linkTarget:link)
    }
    func plan(_ files:[DepotManifest.FileEntry])->SteamDownloadedManifest {
        let total=files.filter { !$0.isDirectory && !$0.isSymlink }.reduce(UInt64(0)) { $0+$1.size }
        let parsed=DepotManifest(depotID:42,manifestGID:99,creationTime:1,filenamesWereEncrypted:false,
            reportedUncompressedSize:total,reportedCompressedSize:UInt64(encrypted.count)*2,
            totalUncompressedSize:total,totalCompressedSize:UInt64(encrypted.count)*2,files:files,signature:Data())
        return .init(authorization:manifest.authorization,host:host,manifest:parsed,cdn:nil)
    }
    let files=[entry("Game.app/A.bin",flags:0x20),entry("Game.app/B.bin"),entry("Game.app/empty",empty:true),
        entry("Game.app/Folder",flags:0x40,empty:true),entry("Game.app/alias",flags:0x200,link:"A.bin",empty:true)]
    let installPlan=plan(files)
    FixtureProtocol.configure([.init(body:encrypted),.init(body:encrypted)])
    var installed=SteamInstallProgress()
    let payload=try await SteamContentInstall.prepare(installPlan,download:download,support:support) {
        precondition(session.activities.count==1,"CDN transfer must retain its session, including final verification")
        installed=$0
    }
    check(session.activities.isEmpty && session.activityStarts==session.activityEnds,"successful transfer releases idle activity")
    check(installed.verifiedFiles==3 && installed.networkChunks==2 && installed.verifiedBytes==UInt64(plain.count)*2,"full staged transfer verifies all files")
    check(try Data(contentsOf:payload.appendingPathComponent("Game.app/A.bin"))==plain,"complete file bytes")
    check(try FileManager.default.destinationOfSymbolicLink(atPath:payload.appendingPathComponent("Game.app/alias").path)=="A.bin","validated Mac link preserved")
    let permissions=try FileManager.default.attributesOfItem(atPath:payload.appendingPathComponent("Game.app/A.bin").path)[.posixPermissions] as! NSNumber
    check(permissions.intValue & 0o111 != 0,"executable permission retained")
    let receiptURL=payload.deletingLastPathComponent().appendingPathComponent("receipt.json")
    let receipt=try JSONDecoder().decode(SteamInstallReceipt.self,from:Data(contentsOf:receiptURL))
    check(receipt.entries.count==5 && receipt.manifestID=="99","complete receipt records exact selected tree")
    check(try Data(contentsOf:sentinel)==Data("working game is preserved".utf8),"working install untouched")
    FixtureProtocol.configure([])
    _ = try await SteamContentInstall.prepare(installPlan,download:download,support:support) { installed=$0 }
    check(FixtureProtocol.requests().isEmpty && installed.networkChunks==0 && installed.localChunks==2,"resume rehashes complete files and sends no requests")
    let damaged=payload.appendingPathComponent("Game.app/A.bin")
    try Data("damaged staging".utf8).write(to:damaged)
    FixtureProtocol.configure([.init(body:encrypted)])
    _ = try await SteamContentInstall.prepare(installPlan,download:download,support:support) { installed=$0 }
    check(FixtureProtocol.requests().count==1 && installed.networkChunks==1 && installed.localChunks==1,"corrupt staged file downloads only its missing chunk")
    check(try Data(contentsOf:damaged)==plain,"repaired file hash")
    try FileManager.default.removeItem(at:damaged)
    try FileManager.default.createSymbolicLink(atPath:damaged.path,withDestinationPath:sentinel.path)
    FixtureProtocol.configure([])
    await rejects("staged leaf symlink") { _ = try await SteamContentInstall.prepare(installPlan,download:download,support:support) {_ in} }
    check(FixtureProtocol.requests().isEmpty && !FileManager.default.fileExists(atPath:receiptURL.path),"unsafe tree never remains marked ready")
    check(try Data(contentsOf:sentinel)==Data("working game is preserved".utf8),"symlink attack does not truncate outside bytes")
    let escapeSupport=support.appendingPathComponent("escape-case")
    let escaped=plan([entry("Game.app/link",flags:0x200,link:"../../outside",empty:true)])
    await rejects("symlink graph escapes root") { _ = try await SteamContentInstall.prepare(escaped,download:download,support:escapeSupport) {_ in} }
    check(!FileManager.default.fileExists(atPath:escapeSupport.path),"bad manifest rejected before filesystem writes")
    let failureSupport=support.appendingPathComponent("network-failure")
    FixtureProtocol.configure([.init(error:leak),.init(body:encrypted)])
    await rejects("transfer failure") { _ = try await SteamContentInstall.prepare(installPlan,download:download,support:failureSupport) {_ in} }
    check(!FileManager.default.fileExists(atPath:failureSupport.appendingPathComponent("TCDownloads/depot-42-99/receipt.json").path),"failed transfer has no ready marker")
    session.steamID=2;FixtureProtocol.configure([])
    await rejects("account changed before resume") { _ = try await SteamContentInstall.prepare(installPlan,download:download,support:support) {_ in} }
    check(FixtureProtocol.requests().isEmpty,"changed account never resumes a previous authorization")
    session.steamID=1
    let cancelledSupport=support.appendingPathComponent("cancelled")
    let cancelInstall=Task { @MainActor in
        withUnsafeCurrentTask { $0?.cancel() }
        return try await SteamContentInstall.prepare(installPlan,download:download,support:cancelledSupport) {_ in}
    }
    do { _ = try await cancelInstall.value;preconditionFailure() } catch is CancellationError { checks+=1 }
    check(!FileManager.default.fileExists(atPath:cancelledSupport.path),"cancel before install creates no staging")
    check(session.activities.isEmpty && session.activityStarts==session.activityEnds,"all resume, IO, network and cancellation paths release idle activity")
    let changedSupport=support.appendingPathComponent("account-during-transfer")
    FixtureProtocol.configure([])
    await rejects("activity does not authorize changed account") {
        _ = try await SteamContentInstall.prepare(installPlan,download:download,support:changedSupport) { _ in session.steamID=2 }
    }
    check(FixtureProtocol.requests().isEmpty && session.activities.isEmpty,"account change still stops all CDN requests and releases activity")
    print("Steam content download: \(checks) offline URLSession bounds, redirects, cancellation, sanitized errors, manifest and verified-chunk pipeline checks PASS; URLProtocol intercepts all requests")
}
try await exercise()
