// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662. Offline synthetic CM replies; no account or network.
import Foundation

func keyReply(result:UInt64=1,depot:UInt64=42,key:Data=Data((0..<32).map { UInt8($0) })) -> Data {
    var e=ProtobufEncoder();e.writeUInt64(fieldNumber:1,value:result)
    e.writeUInt64(fieldNumber:2,value:depot);e.writeBytes(fieldNumber:3,value:key);return e.data
}
func codeReply(_ code:UInt64=123) -> Data {
    var e=ProtobufEncoder();e.writeUInt64(fieldNumber:1,value:code);return e.data
}
func tokenReply(_ token:String="?auth=fixture%2Ftoken",expiration:UInt64=2000) -> Data {
    var e=ProtobufEncoder();e.writeString(fieldNumber:1,value:token)
    e.writeUInt64(fieldNumber:2,value:expiration);return e.data
}
func numbers(_ data:Data) throws -> [UInt32:UInt64] {
    var d=ProtobufDecoder(data),values:[UInt32:UInt64]=[:]
    while let tag=try d.readTag() { precondition(tag.wireType == .varint);values[tag.fieldNumber]=try d.readVarint() }
    return values
}

@MainActor final class Scripted: SteamCMSession {
    var cellID:UInt32=1,steamID:UInt64=1
    var calls:[String]=[]
    var keyBody=keyReply(),codeBody=codeReply(),tokenBody=tokenReply()
    var codeResult:Int32=1,tokenResult:Int32=1
    var keyType:EMsg = .clientGetDepotDecryptionKeyResponse,protobuf=true
    var connectFailure=false
    var onKey:((Scripted)->Void)?,onCode:((Scripted)->Void)?,onToken:((Scripted)->Void)?
    func ensureConnected() async throws { calls.append("connect");if connectFailure { throw SteamError.disconnected } }
    func awaitLicenseList(timeout:TimeInterval) async throws -> [UInt32] { preconditionFailure("not a library lookup") }
    func sendAndWaitPICS(eMsg:EMsg,body:Data,timeout:TimeInterval) async throws -> [SteamMessageCodec.IncomingMessage] { preconditionFailure("not a library lookup") }
    func sendAndWait(eMsg:EMsg,body:Data,responseEMsg:EMsg,timeout:TimeInterval) async throws -> SteamMessageCodec.IncomingMessage {
        calls.append("key")
        precondition(eMsg == .clientGetDepotDecryptionKey && responseEMsg == .clientGetDepotDecryptionKeyResponse && timeout == 15)
        let fields=try numbers(body);precondition(fields == [1:42,2:1444480])
        onKey?(self)
        return .init(eMsg:keyType,rawEMsg:keyType.rawValue,isProtobuf:protobuf,header:CMsgProtoBufHeader(),body:keyBody)
    }
    func callServiceMethod(method:SteamServiceMethod,body:Data,timeout:TimeInterval) async throws -> Data {
        preconditionFailure("EResult must never be discarded")
    }
    func callServiceMethodWithResult(method:SteamServiceMethod,body:Data,timeout:TimeInterval) async throws -> (eresult:Int32,body:Data) {
        precondition(timeout == 15)
        if method == .getManifestRequestCode {
            calls.append("code");let fields=try numbers(body)
            precondition(fields == [1:1444480,2:42,3:99]);onCode?(self)
            return (codeResult,codeBody)
        }
        precondition(method == .getCDNAuthToken);calls.append("token")
        var decoder=ProtobufDecoder(body),values:[UInt32:UInt64]=[:],host=""
        while let tag=try decoder.readTag() {
            if tag.fieldNumber == 2 { precondition(tag.wireType == .lengthDelimited);host=try decoder.readString() }
            else { precondition(tag.wireType == .varint);values[tag.fieldNumber]=try decoder.readVarint() }
        }
        precondition(values == [1:42,3:1444480] && host == "cache.steamcontent.com")
        onToken?(self);return(tokenResult,tokenBody)
    }
}

@MainActor func exercise() async throws {
    var checks=0
    func check(_ value:Bool,_ reason:String) { precondition(value,reason);checks+=1 }
    func rejects(_ reason:String,_ body:() async throws -> Void) async {
        do { try await body();preconditionFailure("Accepted invalid fixture: "+reason) }
        catch { checks+=1 }
    }
    let selection=SteamDepotSelection(depotID:42,manifestID:99)
    let session=Scripted(),client=SteamContentAuthorization(session:session)
    let authorized=try await client.authorize(selection)
    check(authorized.accountID == 1 && authorized.selection.appID == 1444480 && authorized.selection.manifestID == 99,"selected session/version identity")
    check(authorized.key == Data((0..<32).map { UInt8($0) }) && authorized.manifestRequestCode == 123,"authorized key and varint request code")
    check(session.calls == ["connect","key","code"],"one finite request per stage")
    let host=try SteamContentHost("CACHE.STEAMCONTENT.COM")
    check(host.name == "cache.steamcontent.com","case canonicalized")
    check(try host.manifestURL(authorized).absoluteString == "https://cache.steamcontent.com/depot/42/manifest/99/5/123","manifest path")
    check(try host.chunkURL(depotID:42,sha1:Data(repeating:0xaa,count:20)).path == "/depot/42/chunk/"+String(repeating:"aa",count:20),"chunk SHA path")
    let token=try await client.cdnAuthorization(for:authorized,host:host,now:1000)
    check(token.expiresAt == 2000,"expiry is preserved")
    check(try host.manifestURL(authorized,authorization:token).absoluteString.hasSuffix("?auth=fixture%2Ftoken"),"signed query is not double encoded")
    check(try SteamContentHost("steampipe.akamaized.net").name == "steampipe.akamaized.net","known fallback HTTPS host")
    for invalid in ["https://cache.steamcontent.com","cache.steamcontent.com:80","cache.steamcontent.com/evil","cache.steamcontent.com@evil.com","cache.steamcontent.com.evil.com","evilsteamcontent.com","evil.akamaized.net","127.0.0.1","localhost","a..steamcontent.com","-a.steamcontent.com","a-.steamcontent.com","a*.steamcontent.com","a.steamcontent.com\n",String(repeating:"a",count:64)+".steamcontent.com"] {
        await rejects("host") { _ = try SteamContentHost(invalid) }
    }
    for size in [0,19,21] { await rejects("chunk hash length") { _ = try host.chunkURL(depotID:42,sha1:Data(count:size)) } }
    await rejects("zero depot URL") { _ = try host.chunkURL(depotID:0,sha1:Data(count:20)) }
    for invalid in ["?", "&", "?auth=%", "?auth=%2", "?auth=%QQ", "?auth=space here", "?auth=x#fragment", "?auth=x\r\nHeader:y", "?auth=中文", String(repeating:"a",count:8193)] {
        await rejects("token query") { _ = try SteamCDNAuthorization(token:invalid,expiration:2000,now:1000) }
    }
    let bare=try SteamCDNAuthorization(token:"a+/=",expiration:0,now:1000)
    let url=try host.manifestURL(authorized,authorization:bare)
    check(URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems?.first?.value == "a+/=","bare tokens become one encoded auth value")
    let noToken=try SteamCDNAuthorization(token:"",expiration:0,now:1000)
    check(try host.manifestURL(authorized,authorization:noToken).query == nil,"empty successful token needs no auth query")
    for expiry in [UInt32(999),1000] { await rejects("expired token") { _ = try SteamCDNAuthorization(token:"a",expiration:expiry,now:1000) } }
    await rejects("invalid clock") { _ = try SteamCDNAuthorization(token:"a",expiration:2000,now:.nan) }

    for configure in [
        { (s:Scripted) in s.keyBody=keyReply(result:5) },
        { s in s.keyBody=keyReply(depot:43) },
        { s in s.keyBody=keyReply(key:Data(count:31)) },
        { s in s.keyBody=keyReply(key:Data(count:33)) },
        { s in s.keyBody=keyReply(depot:UInt64(UInt32.max)+1) },
        { s in s.keyBody=keyReply()+keyReply() },
        { s in s.keyBody=Data(repeating:0,count:16385) },
        { s in s.keyBody=Data([0x0d,1,0,0,0]) },
        { s in s.keyType = .clientHeartBeat },
        { s in s.protobuf=false },
        { s in s.onKey = { $0.steamID=2 } }
    ] {
        let s=Scripted();configure(s)
        await rejects("key authorization") { _ = try await SteamContentAuthorization(session:s).authorize(selection) }
        check(!s.calls.contains("code"),"invalid/refused key never requests manifest code")
    }
    for configure in [
        { (s:Scripted) in s.codeResult=15 },
        { s in s.codeBody=codeReply()+codeReply() },
        { s in var e=ProtobufEncoder();e.writeFixed64(fieldNumber:1,value:123);s.codeBody=e.data },
        { s in s.codeBody=Data([8])+Data(repeating:255,count:9)+Data([2]) },
        { s in s.codeBody=Data(repeating:0,count:16385) },
        { s in s.onCode = { $0.steamID=2 } }
    ] {
        let s=Scripted();configure(s)
        await rejects("manifest authorization") { _ = try await SteamContentAuthorization(session:s).authorize(selection) }
    }
    for body in [Data(),codeReply(0),codeReply(UInt64.max)] {
        let s=Scripted();s.codeBody=body
        let value=try await SteamContentAuthorization(session:s).authorize(selection)
        let expected=(try numbers(body))[1] ?? 0
        check(value.manifestRequestCode == expected,"explicit success code bounds including absent legacy code")
    }
    for configure in [
        { (s:Scripted) in s.steamID=0 },
        { s in s.connectFailure=true }
    ] {
        let s=Scripted();configure(s)
        await rejects("missing session") { _ = try await SteamContentAuthorization(session:s).authorize(selection) }
        check(s.calls == ["connect"],"not authenticated never requests key")
    }
    for invalid in [SteamDepotSelection(depotID:0,manifestID:99),SteamDepotSelection(depotID:42,manifestID:0)] {
        let s=Scripted()
        await rejects("invalid selection") { _ = try await SteamContentAuthorization(session:s).authorize(invalid) }
        check(s.calls.isEmpty,"invalid selection never connects")
    }
    for configure in [
        { (s:Scripted) in s.tokenResult=15 },
        { s in s.tokenBody=tokenReply()+tokenReply() },
        { s in s.tokenBody=tokenReply(expiration:UInt64(UInt32.max)+1) },
        { s in s.tokenBody=tokenReply(expiration:1000) },
        { s in s.tokenBody=tokenReply("?auth=%xx") },
        { s in s.tokenBody=tokenReply(String(repeating:"a",count:8193)) },
        { s in s.onToken = { $0.steamID=2 } }
    ] {
        let s=Scripted();configure(s)
        await rejects("CDN authorization") { _ = try await SteamContentAuthorization(session:s).cdnAuthorization(for:authorized,host:host,now:1000) }
    }
    let empty=Scripted();empty.tokenBody=Data()
    let emptyAuth=try await SteamContentAuthorization(session:empty).cdnAuthorization(for:authorized,host:host,now:1000)
    check(try host.manifestURL(authorized,authorization:emptyAuth).query == nil,"explicit successful empty CDN reply")
    for stage in ["before","key","code","token"] {
        let s=Scripted()
        let task=Task { @MainActor in
            func cancel() { withUnsafeCurrentTask { $0?.cancel() } }
            if stage == "before" { cancel() }
            if stage == "key" { s.onKey={ _ in cancel() } }
            if stage == "code" { s.onCode={ _ in cancel() } }
            if stage == "token" {
                s.onToken={ _ in cancel() }
                _ = try await SteamContentAuthorization(session:s).cdnAuthorization(for:authorized,host:host,now:1000)
            } else { _ = try await SteamContentAuthorization(session:s).authorize(selection) }
        }
        do { try await task.value;preconditionFailure("cancellation ignored") }
        catch is CancellationError { checks+=1 }
        if stage == "before" { check(s.calls.isEmpty,"cancelled request never connects") }
        if stage == "key" { check(!s.calls.contains("code"),"cancelled key never continues") }
    }
    print("Steam content authorization: \(checks) offline selection, wire, refusal, account-change, cancellation and HTTPS endpoint checks PASS; no login or CDN requests")
}
try await exercise()
