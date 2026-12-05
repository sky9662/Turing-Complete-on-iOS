// SPDX-License-Identifier: GPL-3.0-only
// Bounded fixed-game metadata; no credentials, keys or game bytes are persisted.
// PICS field construction follows the already pinned BCD SwiftSteam messages.
import Foundation

struct SteamGameVersion: Equatable, Sendable {
    let manifest:UInt64
    let build:String?
}

indirect enum SteamGameKV {
    case text(String), object([String:[SteamGameKV]])
    func child(_ key:String) throws -> SteamGameKV? {
        guard case .object(let entries)=self else { throw SteamError.invalidMessage }
        guard let matches=entries[key.lowercased()] else { return nil }
        guard matches.count==1 else { throw SteamError.invalidMessage }
        return matches[0]
    }
    var value:String? { if case .text(let text)=self { return text };return nil }
    static func parse(_ input:Data) throws -> Self {
        guard !input.isEmpty,input.count<=4*1024*1024 else { throw SteamError.invalidMessage }
        var bytes=Array(input)
        if bytes.last==0 { bytes.removeLast() }
        guard !bytes.contains(0),String(bytes:bytes,encoding:.utf8) != nil else { throw SteamError.invalidMessage }
        var position=0,nodes=0
        enum Token { case open,close,text(String) }
        func token() throws -> Token? {
            while position<bytes.count {
                if [9,10,13,32].contains(bytes[position]) { position+=1;continue }
                if bytes[position]==47,position+1<bytes.count,bytes[position+1]==47 {
                    while position<bytes.count,bytes[position] != 10 { position+=1 };continue
                }
                break
            }
            guard position<bytes.count else { return nil }
            let first=bytes[position];position+=1
            if first==123 { return .open };if first==125 { return .close }
            var value:[UInt8]=[]
            if first==34 {
                var closed=false
                while position<bytes.count {
                    let byte=bytes[position];position+=1
                    if byte==34 { closed=true;break }
                    if byte==92,position<bytes.count,bytes[position]==34 || bytes[position]==92 {
                        value.append(bytes[position]);position+=1
                    } else { value.append(byte) }
                    guard value.count<=65536 else { throw SteamError.invalidMessage }
                }
                guard closed else { throw SteamError.invalidMessage }
            } else {
                value.append(first)
                while position<bytes.count,![9,10,13,32,34,123,125].contains(bytes[position]) {
                    value.append(bytes[position]);position+=1
                    guard value.count<=65536 else { throw SteamError.invalidMessage }
                }
            }
            guard let text=String(bytes:value,encoding:.utf8) else { throw SteamError.invalidMessage }
            return .text(text)
        }
        func object(_ depth:Int,_ nested:Bool) throws -> Self {
            guard depth<=48 else { throw SteamError.invalidMessage }
            var values:[String:[Self]]=[:]
            while let next=try token() {
                if case .close=next { guard nested else { throw SteamError.invalidMessage };return .object(values) }
                guard case .text(let key)=next,!key.isEmpty,key.utf8.count<=1024,
                      let value=try token() else { throw SteamError.invalidMessage }
                nodes+=1;guard nodes<=50000 else { throw SteamError.invalidMessage }
                switch value {
                case .open: values[key.lowercased(),default:[]].append(try object(depth+1,true))
                case .text(let text):values[key.lowercased(),default:[]].append(.text(text))
                case .close:throw SteamError.invalidMessage
                }
            }
            guard !nested else { throw SteamError.invalidMessage }
            return .object(values)
        }
        return try object(0,false)
    }
}

@MainActor final class SteamGameCatalog {
    static let app:UInt32=1444480,depot:UInt32=1444482
    private let session:any SteamCMSession
    init(session:any SteamCMSession){self.session=session}
    private func account(_ expected:UInt64) throws {
        try Task.checkCancellation()
        guard expected>0,session.steamID==expected else { throw SteamError.authenticationFailed("Sign in to the same Steam account again.") }
    }
    private static func number(_ text:String?) throws -> UInt64 {
        guard let text,!text.isEmpty,text.utf8.count<=20,text.utf8.allSatisfy({48...57 ~= $0}),
              let value=UInt64(text),value>0 else { throw SteamError.invalidMessage }
        return value
    }
    static func version(_ data:Data) throws -> SteamGameVersion {
        let tree=try SteamGameKV.parse(data)
        let numeric=try tree.child(String(app)),named=try tree.child("appinfo")
        guard numeric==nil || named==nil else { throw SteamError.invalidMessage }
        let info=numeric ?? named ?? tree
        if let id=try info.child("appid") { guard try number(id.value)==UInt64(app) else { throw SteamError.invalidMessage } }
        guard let depots=try info.child("depots"),let selected=try depots.child(String(depot)),
              let config=try selected.child("config"),let os=try config.child("oslist")?.value,
              os.lowercased().split(separator:",").map({$0.trimmingCharacters(in:.whitespaces)}).contains("macos"),
              let manifests=try selected.child("manifests"),let published=try manifests.child("public") else { throw SteamError.invalidMessage }
        let manifest:UInt64
        if let flat=published.value { manifest=try number(flat) }
        else { manifest=try number(try published.child("gid")?.value) }
        var build:String?
        if let branches=try depots.child("branches"),let publicBranch=try branches.child("public"),let value=try publicBranch.child("buildid")?.value {
            let parsed=try number(value);guard parsed<=UInt64(UInt32.max) else { throw SteamError.invalidMessage };build=value
        }
        return SteamGameVersion(manifest:manifest,build:build)
    }
    private static func token(_ data:Data) throws -> UInt64 {
        guard data.count<=64*1024 else { throw SteamError.invalidMessage }
        var decoder=ProtobufDecoder(data),result:UInt64?,denied=false
        while let field=try decoder.readTag() {
            if field.fieldNumber==3 {
                guard field.wireType == .lengthDelimited,result==nil else { throw SteamError.invalidMessage }
                var sub=ProtobufDecoder(try decoder.readBytes(maximum:4096)),seen=Set<UInt32>(),id:UInt64?,value:UInt64=0
                while let tag=try sub.readTag() {
                    if tag.fieldNumber==1 || tag.fieldNumber==2 {
                        guard tag.wireType == .varint,seen.insert(tag.fieldNumber).inserted else { throw SteamError.invalidMessage }
                        let number=try sub.readVarint();if tag.fieldNumber==1 { id=number } else { value=number }
                    } else { try sub.skip(wireType:tag.wireType) }
                }
                guard id==UInt64(app) else { throw SteamError.invalidMessage };result=value
            } else if field.fieldNumber==4 { denied=true;try decoder.skip(wireType:field.wireType) }
            else { try decoder.skip(wireType:field.wireType) }
        }
        guard !denied,let result else { throw SteamError.appInfoNotFound(app) };return result
    }
    private static func buffer(_ data:Data) throws -> (content:Data?,pending:Bool) {
        guard data.count<=4*1024*1024 else { throw SteamError.invalidMessage }
        var decoder=ProtobufDecoder(data),found:Data?,pending=false,sawPending=false
        while let field=try decoder.readTag() {
            if field.fieldNumber==1 {
                guard field.wireType == .lengthDelimited,found==nil else { throw SteamError.invalidMessage }
                var sub=ProtobufDecoder(try decoder.readBytes(maximum:4*1024*1024)),seen=Set<UInt32>(),id:UInt64?,missing=false,content:Data?
                while let tag=try sub.readTag() {
                    if [1,3,5].contains(tag.fieldNumber) {
                        guard seen.insert(tag.fieldNumber).inserted else { throw SteamError.invalidMessage }
                        if tag.fieldNumber==5 { guard tag.wireType == .lengthDelimited else { throw SteamError.invalidMessage };content=try sub.readBytes(maximum:4*1024*1024) }
                        else { guard tag.wireType == .varint else { throw SteamError.invalidMessage };let value=try sub.readVarint();if tag.fieldNumber==1 { id=value } else { guard value<=1 else { throw SteamError.invalidMessage };missing=value==1 } }
                    } else { try sub.skip(wireType:tag.wireType) }
                }
                guard id==UInt64(app),!missing,let content,!content.isEmpty else { throw SteamError.appInfoNotFound(app) };found=content
            } else if field.fieldNumber==6 {
                guard field.wireType == .varint,!sawPending else { throw SteamError.invalidMessage };sawPending=true
                let value=try decoder.readVarint();guard value<=1 else { throw SteamError.invalidMessage };pending=value==1
            } else if field.fieldNumber==2 || field.fieldNumber==4 { throw SteamError.appInfoNotFound(app) }
            else { try decoder.skip(wireType:field.wireType) }
        }
        return (found,pending)
    }
    func current() async throws -> SteamGameVersion {
        try Task.checkCancellation()
        try await session.ensureConnected();let id=session.steamID;try account(id)
        var tokens=CMsgClientPICSAccessTokenRequest();tokens.appids=[Self.app]
        let reply=try await session.sendAndWait(eMsg:.clientPICSAccessTokenRequest,body:tokens.serialize(),responseEMsg:.clientPICSAccessTokenResponse,timeout:20)
        try account(id);guard reply.eMsg == .clientPICSAccessTokenResponse,reply.isProtobuf else { throw SteamError.invalidMessage }
        let access=try Self.token(reply.body)
        var request=CMsgClientPICSProductInfoRequest();request.apps=[.init(appid:Self.app,accessToken:access)]
        let replies=try await session.sendAndWaitPICS(eMsg:.clientPICSProductInfoRequest,body:request.serialize(),timeout:25)
        try account(id);guard !replies.isEmpty,replies.count<=32 else { throw SteamError.invalidMessage }
        var content:Data?,bytes=0
        for (index,message) in replies.enumerated() {
            guard message.eMsg == .clientPICSProductInfoResponse,message.isProtobuf,message.body.count<=8*1024*1024-bytes else { throw SteamError.invalidMessage }
            bytes+=message.body.count
            let parsed=try Self.buffer(message.body)
            guard parsed.pending == (index<replies.count-1) else { throw SteamError.invalidMessage }
            if let value=parsed.content { guard content==nil else { throw SteamError.invalidMessage };content=value }
        }
        guard let content else { throw SteamError.appInfoNotFound(Self.app) };return try Self.version(content)
    }
}
