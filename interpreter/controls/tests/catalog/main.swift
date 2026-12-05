// SPDX-License-Identifier: GPL-3.0-only
// Synthetic product metadata only. No login, account, CDN or live network.
import Foundation
func stage(_ name:String){FileHandle.standardError.write(Data(("Catalog stage: "+name+"\n").utf8))}
func fixtureFailure(_ message:String="",file:StaticString=#fileID,line:UInt=#line)->Never {
    FileHandle.standardError.write(Data("Catalog fixture failure at \(file):\(line): \(message)\n".utf8));exit(1)
}
func fixtureRequire(_ value:Bool,_ message:String="",file:StaticString=#fileID,line:UInt=#line) {
    if !value{fixtureFailure(message,file:file,line:line)}
}
let valid=#"""
"appinfo" { "appid" "1444480" "depots" {
 "1444482" { "config" { "oslist" "macos" } "manifests" { "public" { "gid" "42" } } }
 "branches" { "public" { "buildid" "7" } }
} }
"""#
func access(_ id:UInt64=1444480,_ token:UInt64=99,denied:Bool=false)->Data {
    var e=ProtobufEncoder(),sub=ProtobufEncoder();sub.writeUInt64(fieldNumber:1,value:id);sub.writeUInt64(fieldNumber:2,value:token)
    e.writeSubmessage(fieldNumber:3,value:sub.data);if denied{e.writeUInt32(fieldNumber:4,value:1444480)};return e.data
}
func product(_ text:String?=valid,id:UInt64=1444480,missing:Bool=false,pending:Bool=false)->Data {
    var e=ProtobufEncoder(),sub=ProtobufEncoder()
    if let text{sub.writeUInt64(fieldNumber:1,value:id);sub.writeBool(fieldNumber:3,value:missing);sub.writeBytes(fieldNumber:5,value:Data(text.utf8));e.writeSubmessage(fieldNumber:1,value:sub.data)}
    e.writeBool(fieldNumber:6,value:pending);return e.data
}
func incoming(_ kind:EMsg,_ data:Data,_ protobuf:Bool=true)->SteamMessageCodec.IncomingMessage {
    .init(eMsg:kind,rawEMsg:kind.rawValue,isProtobuf:protobuf,header:CMsgProtoBufHeader(),body:data)
}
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
        fixtureRequire(!Self.replies.isEmpty,"Unexpected HTTP request")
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


@MainActor final class CatalogSession:SteamCMSession {
    var steamID:UInt64=1,cellID:UInt32=42
    var accessBody=access(),products=[product()],tokenKind:EMsg = .clientPICSAccessTokenResponse,protobuf=true
    var onAccess:((CatalogSession)->Void)?,onProducts:((CatalogSession)->Void)?
    var requests=0
    func ensureConnected() async throws{}
    func awaitLicenseList(timeout:TimeInterval) async throws->[UInt32]{fixtureFailure("not a library enumeration")}
    func sendAndWait(eMsg:EMsg,body:Data,responseEMsg:EMsg,timeout:TimeInterval) async throws->SteamMessageCodec.IncomingMessage {
        requests+=1;fixtureRequire(eMsg == .clientPICSAccessTokenRequest && responseEMsg == .clientPICSAccessTokenResponse)
        var d=ProtobufDecoder(body);let tag=try d.readTag();fixtureRequire(tag?.fieldNumber==2 && tag?.wireType == .varint)
        let id=try d.readVarint(),next=try d.readTag();fixtureRequire(id==1444480 && next==nil)
        onAccess?(self);return incoming(tokenKind,accessBody,protobuf)
    }
    func sendAndWaitPICS(eMsg:EMsg,body:Data,timeout:TimeInterval) async throws->[SteamMessageCodec.IncomingMessage] {
        requests+=1;fixtureRequire(eMsg == .clientPICSProductInfoRequest)
        var decoder=ProtobufDecoder(body);var apps=0
        while let tag=try decoder.readTag(){
            if tag.fieldNumber==2 {
                fixtureRequire(tag.wireType == .lengthDelimited);apps+=1
                var sub=ProtobufDecoder(try decoder.readBytes());var fields:[UInt32:UInt64]=[:]
                while let item=try sub.readTag(){fixtureRequire(item.wireType == .varint);fields[item.fieldNumber]=try sub.readVarint()}
                fixtureRequire(fields==[1:1444480,2:99])
            }else {fixtureRequire(tag.fieldNumber==3 && tag.wireType == .varint);let value=try decoder.readVarint();fixtureRequire(value==0)}
        }
        fixtureRequire(apps==1);onProducts?(self)
        return products.map{incoming(.clientPICSProductInfoResponse,$0)}
    }
    func callServiceMethod(method:SteamServiceMethod,body:Data,timeout:TimeInterval) async throws->Data{fixtureFailure("no services")}
    func callServiceMethodWithResult(method:SteamServiceMethod,body:Data,timeout:TimeInterval) async throws->(eresult:Int32,body:Data){fixtureFailure("no services")}
    func sendServiceNotification(method:SteamServiceMethod,body:Data) async throws{fixtureFailure("no notifications")}
}
struct DirectoryReply:SteamContentHTTPTransport {
    let body:Data
    func get(_ url:URL,maximumBytes:Int) async throws->Data {
        fixtureRequire(url.scheme=="https" && url.host=="api.steampowered.com" && url.user==nil && maximumBytes==256*1024)
        let query=URLComponents(url:url,resolvingAgainstBaseURL:false)!.queryItems!
        fixtureRequire(query.map(\.name)==["cell_id","max_servers"] && query.map(\.value)==["42","20"])
        return body
    }
}
@MainActor func exercise() async throws {
    var checks=0
    func check(_ value:Bool,_ label:String){fixtureRequire(value,label);checks+=1}
    func reject(_ label:String,_ body:() async throws->Void) async {
        do{try await body();fixtureFailure(label)}catch{checks+=1}
    }
    stage("modern text VDF")
    check(try SteamGameCatalog.version(Data(valid.utf8))==SteamGameVersion(manifest:42,build:"7"),"modern Mac public version")
    stage("legacy text VDF")
    let legacy=valid.replacingOccurrences(of:"{ \"gid\" \"42\" }",with:"\"42\"")
    check(try SteamGameCatalog.version(Data((legacy+"\0").utf8)).manifest==42,"legacy manifest and one terminal NUL")
    stage("unknown duplicate VDF keys")
    let duplicates=valid.replacingOccurrences(of:"\"appid\"",with:"\"noise\" \"a\" \"noise\" \"b\" \"appid\"")
    check(try SteamGameCatalog.version(Data(duplicates.utf8)).manifest==42,"unknown repeated keys cannot override a selected field")
    stage("VDF refusals")
    for text in [
        valid.replacingOccurrences(of:"\"appid\" \"1444480\"",with:"\"appid\" \"1\""),
        valid.replacingOccurrences(of:"\"1444482\"",with:"\"1444481\""),
        valid.replacingOccurrences(of:"\"macos\"",with:"\"windows\""),
        valid.replacingOccurrences(of:"\"gid\" \"42\"",with:"\"gid\" \"42\" \"GID\" \"43\""),
        valid.replacingOccurrences(of:"\"oslist\" \"macos\"",with:"\"oslist\" \"macos\" \"oslist\" \"windows\""),
        valid.replacingOccurrences(of:"\"42\"",with:"\"0\""),
        valid.replacingOccurrences(of:"\"42\"",with:"\"18446744073709551616\""),
        valid.replacingOccurrences(of:"\"buildid\" \"7\"",with:"\"buildid\" \"4294967296\""),
        String(valid.dropLast()),valid+" }",valid+" \"unfinished",valid+"\0junk",String(repeating:"x { ",count:50)+String(repeating:"}",count:50)
    ] {await reject("invalid or ambiguous version") {_ = try SteamGameCatalog.version(Data(text.utf8))}}
    await reject("invalid UTF8"){_ = try SteamGameKV.parse(Data([255]))}
    await reject("VDF bound"){_ = try SteamGameKV.parse(Data(repeating:32,count:4*1024*1024+1))}
    await reject("depth bound"){_ = try SteamGameKV.parse(Data((String(repeating:"x { ",count:64)+String(repeating:"}",count:64)).utf8))}
    await reject("key bound"){_ = try SteamGameKV.parse(Data((String(repeating:"k",count:1025)+" v").utf8))}
    await reject("string bound"){_ = try SteamGameKV.parse(Data(("key \""+String(repeating:"v",count:65537)+"\"").utf8))}
    await reject("node bound"){_ = try SteamGameKV.parse(Data(String(repeating:"key value ",count:50001).utf8))}
    stage("single PICS reply")
    let normal=CatalogSession();check(try await SteamGameCatalog(session:normal).current().manifest==42,"real request/response path with synthetic PICS")
    stage("multipart PICS reply")
    let parts=CatalogSession();parts.products=[product(valid,pending:true),product(nil)]
    check(try await SteamGameCatalog(session:parts).current().manifest==42,"response_pending is a bool; terminal empty part is required")
    stage("PICS refusal/account/cancellation")
    let configurations:[(CatalogSession)->Void] = [
        {$0.accessBody=access(1)},{$0.accessBody=access(4296411776)},{$0.accessBody=access(denied:true)},{$0.protobuf=false},{$0.tokenKind = .clientGetDepotDecryptionKeyResponse},
        {$0.products=[product(id:1)]},{$0.products=[product(missing:true)]},{$0.products=[]},
        {$0.products=[product(pending:true)]},{$0.products=[product(),product()]},
        {$0.onAccess={$0.steamID=2}},{$0.onProducts={$0.steamID=0}}
    ]
    for configure in configurations{let mock=CatalogSession();configure(mock);await reject("refusal/identity/change/partial reply"){_ = try await SteamGameCatalog(session:mock).current()}}
    var pending=ProtobufEncoder();pending.writeUInt32(fieldNumber:6,value:2)
    await reject("bool is not an arbitrary count"){_ = try CMsgClientPICSProductInfoResponse.deserialize(from:pending.data)}
    var duplicate=ProtobufEncoder();duplicate.writeTag(fieldNumber:6,wireType:.varint);duplicate.writeVarint(0);duplicate.writeBool(fieldNumber:6,value:true)
    await reject("duplicate pending framing"){_ = try CMsgClientPICSProductInfoResponse.deserialize(from:duplicate.data)}
    let cancelled=CatalogSession(),task=Task{try await SteamGameCatalog(session:cancelled).current()};task.cancel()
    await reject("cancel before network"){_ = try await task.value};check(cancelled.requests==0,"cancelled lookup sends no PICS requests")
    stage("HTTPS directory host selection")
    let good:[String:Any] = ["vhost":"cache.steamcontent.com","https_support":"mandatory","allowed_app_ids":[1444480]]
    let bad:[[String:Any]] = [
        ["vhost":"cdn.example.com","https_support":"mandatory"],
        ["vhost":"plain.steamcontent.com","https_support":"unavailable"],
        ["vhost":"proxy.steamcontent.com","https_support":"mandatory","use_as_proxy":true],
        ["vhost":"wrong.steamcontent.com","https_support":"mandatory","allowed_app_ids":[4296411776]]
    ]
    let data=try JSONSerialization.data(withJSONObject:["response":["servers":bad+[good,good]]])
    let directory=SteamContentDirectory(http:DirectoryReply(body:data));let hosts=try await directory.servers(cell:42)
    check(hosts.map(\.name)==["cache.steamcontent.com","steampipe.akamaized.net"],"HTTPS whitelist, proxy, app restriction, dedup and Valve-only fallback")
    stage("actual bounded HTTP stream")
    let configuration=URLSessionConfiguration.ephemeral;configuration.protocolClasses=[FixtureProtocol.self]
    let http=SteamDirectoryHTTP(configuration:configuration)
    let endpoint=URL(string:"https://api.steampowered.com/IContentServerDirectoryService/GetServersForSteamPipe/v1/?cell_id=42&max_servers=20")!
    FixtureProtocol.configure([.init(body:Data([1,2,3]),length:3)])
    check(try await http.get(endpoint,maximumBytes:3)==Data([1,2,3]),"actual bounded directory HTTP stream")
    for reply in [FixtureProtocol.Reply(body:Data([1,2,3]),length:100),.init(body:Data([1,2,3])),.init(status:403)] {
        FixtureProtocol.configure([reply]);await reject("directory response bound/status"){_ = try await http.get(endpoint,maximumBytes:2)}
    }
    FixtureProtocol.configure([.init(status:302,redirect:URL(string:"https://evil.example/")!)])
    await reject("directory redirect"){_ = try await http.get(endpoint,maximumBytes:32)}
    check(FixtureProtocol.requests().count==1,"directory never follows a redirect")
    for invalid in ["http://api.steampowered.com/",endpoint.absoluteString+"&token=secret",endpoint.absoluteString.replacingOccurrences(of:"/v1/",with:"/v1%2F"),endpoint.absoluteString+"#fragment",endpoint.absoluteString.replacingOccurrences(of:"cell_id=42",with:"cell_id=4294967296")] {
        FixtureProtocol.configure([]);await reject("invalid directory endpoint"){_ = try await http.get(URL(string:invalid)!,maximumBytes:32)}
        check(FixtureProtocol.requests().isEmpty,"invalid endpoint sends nothing")
    }
    FixtureProtocol.configure([.init(error:NSError(domain:NSURLErrorDomain,code:-1009,userInfo:[NSLocalizedDescriptionKey:"private transport detail"]))])
    do{_ = try await http.get(endpoint,maximumBytes:32);fixtureFailure()}catch{check(!error.localizedDescription.contains("private transport detail"),"directory error hides transport payload")}
    stage("bounded install availability recovery")
    let other=try SteamContentHost("other.steamcontent.com"),fallback=try SteamContentHost("steampipe.akamaized.net")
    let candidates=[try SteamContentHost("cache.steamcontent.com"),other,fallback]
    var attempts:[String]=[],retries:[Int]=[]
    let recovered:Int=try await SteamContentRecovery.run(hosts:candidates,retry:{retries.append($0)}){host in
        attempts.append(host.name);if attempts.count==1{throw SteamError.contentHTTP(404)};return 7
    }
    check(recovered==7 && attempts==Array(candidates.prefix(2)).map(\.name) && retries==[1],"a missing cache retries a distinct official host")
    for refusal in [SteamError.contentRefused(403),.contentHTTP(401),.contentHTTP(429),.checksumMismatch,.authenticationFailed("fixture-secret"),.transportFailed(domain:"network",code:-1202)] {
        attempts=[];retries=[]
        await reject("authorization/rate/integrity/TLS refusal never fails over"){
            let _:Int=try await SteamContentRecovery.run(hosts:candidates,retry:{retries.append($0)}){host in attempts.append(host.name);throw refusal}
        }
        check(attempts.count==1 && retries.isEmpty,"refusal stops before another host")
    }
    check(SteamContentRecovery.availability(SteamError.transportFailed(domain:"network",code:-1005)),"connection loss can resume on another official server")
    check(!SteamContentRecovery.availability(SteamError.contentHTTP(400)),"invalid requests do not fail over")
    check(SteamContentRecovery.code(SteamError.authenticationFailed("fixture-secret"))=="authentication","diagnostic has no response text")
    attempts=[]
    await reject("duplicate hosts"){
        let _:Int=try await SteamContentRecovery.run(hosts:[other,other],retry:{_ in}){host in attempts.append(host.name);return 1}
    }
    check(attempts.isEmpty,"invalid recovery set starts no request")
    let cancelledRecovery=Task{ @MainActor in
        let _:Int=try await SteamContentRecovery.run(hosts:candidates,retry:{_ in fixtureFailure("cancelled job retried")}){host in
            attempts.append(host.name);withUnsafeCurrentTask{$0?.cancel()};throw SteamError.contentHTTP(503)
        }
    }
    await reject("cancelled recovery"){try await cancelledRecovery.value};check(attempts.count==1,"cancellation stops before a second host")
    print("Steam catalog: \(checks) synthetic Mac version, PICS identity/boolean framing, cancellation, VDF bounds and HTTPS directory checks PASS; no network or account used")
}
try await exercise()
