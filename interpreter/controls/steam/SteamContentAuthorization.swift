// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright 2026 sky9662.
// Madeira Converter Exception: see LICENSE-EXCEPTION.md.
// CM request construction adapted from BCD DepotDownloader.swift, copyright
// 2026 Jfishin, 125hz, intraducine and David Brookes, revision
// 8c784fe01359ece82158567676948628f5f41099; original notices retained there.
// Modified 2026-12-04: strict response types/identity, account-change and
// cancellation checks; no credential persistence, fallback on refusal or logging.
// Wire authority: SteamTracking/Protobufs steammessages_contentsystem.steamclient.proto.
import Foundation

struct SteamDepotSelection {
    let appID: UInt32 = 1444480
    let depotID: UInt32
    let manifestID: UInt64
}

// Deliberately not Codable: keys/codes are in-memory session state only.
struct SteamAuthorizedDepot {
    let selection: SteamDepotSelection
    let accountID: UInt64
    let key: Data
    let manifestRequestCode: UInt64
}

struct SteamContentHost: Equatable {
    let name: String
    init(_ raw: String) throws {
        guard !raw.isEmpty,raw.utf8.count <= 253 else { throw SteamError.invalidMessage }
        let name=raw.lowercased()
        let ascii=Set("abcdefghijklmnopqrstuvwxyz0123456789-".utf8)
        let labels=name.split(separator:".",omittingEmptySubsequences:false)
        guard name.utf8.count <= 253, labels.count >= 3,
              labels.allSatisfy({ label in
                  !label.isEmpty && label.utf8.count <= 63 &&
                  label.first != "-" && label.last != "-" && label.utf8.allSatisfy(ascii.contains)
              }), name.hasSuffix(".steamcontent.com") || name.hasSuffix(".steamstatic.com") ||
                  name == "steampipe.akamaized.net" else { throw SteamError.invalidMessage }
        self.name=name
    }
    private func url(_ path: String, authorization: SteamCDNAuthorization?) throws -> URL {
        var components=URLComponents()
        components.scheme="https";components.host=name;components.path=path
        components.percentEncodedQuery=authorization?.query
        guard let url=components.url else { throw SteamError.invalidMessage }
        return url
    }
    func manifestURL(_ depot: SteamAuthorizedDepot, authorization: SteamCDNAuthorization? = nil) throws -> URL {
        try url("/depot/\(depot.selection.depotID)/manifest/\(depot.selection.manifestID)/5/\(depot.manifestRequestCode)",authorization:authorization)
    }
    func chunkURL(depotID: UInt32, sha1: Data, authorization: SteamCDNAuthorization? = nil) throws -> URL {
        guard depotID != 0, sha1.count == 20 else { throw SteamError.invalidMessage }
        let hash=sha1.map { String(format:"%02x",$0) }.joined()
        return try url("/depot/\(depotID)/chunk/\(hash)",authorization:authorization)
    }
}

struct SteamCDNAuthorization {
    fileprivate let query: String?
    let expiresAt: TimeInterval?
    init(token: String, expiration: UInt32, now: TimeInterval) throws {
        guard token.utf8.count <= 8192, now.isFinite, now >= 0 else { throw SteamError.invalidMessage }
        if token.isEmpty { query=nil;expiresAt=nil;return }
        guard expiration == 0 || TimeInterval(expiration) > now else { throw SteamError.authenticationFailed("Steam's content authorization has expired.") }
        let allowed=Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~!$&'()*+,;=:@/?%".utf8)
        guard token.utf8.allSatisfy(allowed.contains) else { throw SteamError.invalidMessage }
        let value: String
        if token.first == "?" || token.first == "&" { value=String(token.dropFirst()) }
        else {
            let safe=CharacterSet.alphanumerics.union(CharacterSet(charactersIn:"-._~"))
            guard let encoded=token.addingPercentEncoding(withAllowedCharacters:safe) else { throw SteamError.invalidMessage }
            value="auth="+encoded
        }
        let bytes=Array(value.utf8), hex=Set("0123456789abcdefABCDEF".utf8)
        var index=0
        while index < bytes.count {
            if bytes[index] == 37 {
                guard index+2 < bytes.count,hex.contains(bytes[index+1]),hex.contains(bytes[index+2]) else { throw SteamError.invalidMessage }
                index+=3
            } else { index+=1 }
        }
        guard !value.isEmpty else { throw SteamError.invalidMessage }
        query=value;expiresAt=expiration == 0 ? nil : TimeInterval(expiration)
    }
}

@MainActor
final class SteamContentAuthorization {
    private let session: any SteamCMSession
    init(session: any SteamCMSession) { self.session=session }
    func validate(_ depot:SteamAuthorizedDepot) throws { _ = try account(depot.accountID) }
    private func account(_ expected: UInt64? = nil) throws -> UInt64 {
        try Task.checkCancellation()
        guard session.steamID != 0, expected == nil || expected == session.steamID else {
            throw SteamError.authenticationFailed("Sign in to the same Steam account before downloading.")
        }
        return session.steamID
    }
    private static func decoder(_ body: Data) throws -> ProtobufDecoder {
        guard body.count <= 16*1024 else { throw SteamError.invalidMessage }
        return ProtobufDecoder(body)
    }
    private static func field(_ tag: (fieldNumber: UInt32, wireType: ProtoWireType),
                              _ type: ProtoWireType, _ seen: inout Set<UInt32>) throws {
        guard tag.wireType == type,seen.insert(tag.fieldNumber).inserted else { throw SteamError.invalidMessage }
    }
    func authorize(_ selection: SteamDepotSelection) async throws -> SteamAuthorizedDepot {
        try Task.checkCancellation()
        guard selection.depotID != 0, selection.manifestID != 0 else { throw SteamError.invalidMessage }
        try await session.ensureConnected()
        let accountID=try account()
        var request=CMsgClientGetDepotDecryptionKey()
        request.appID=selection.appID;request.depotID=selection.depotID
        let reply=try await session.sendAndWait(eMsg:.clientGetDepotDecryptionKey,body:request.serialize(),
            responseEMsg:.clientGetDepotDecryptionKeyResponse,timeout:15)
        _ = try account(accountID)
        guard reply.eMsg == .clientGetDepotDecryptionKeyResponse,reply.isProtobuf else { throw SteamError.invalidMessage }
        var decoder=try Self.decoder(reply.body),seen=Set<UInt32>()
        var result:UInt64=0,depot:UInt64=0,key=Data()
        while let tag=try decoder.readTag() {
            switch tag.fieldNumber {
            case 1,2:
                try Self.field(tag,.varint,&seen)
                let value=try decoder.readVarint()
                guard value <= UInt64(UInt32.max) else { throw SteamError.invalidMessage }
                if tag.fieldNumber == 1 { result=value } else { depot=value }
            case 3: try Self.field(tag,.lengthDelimited,&seen);key=try decoder.readBytes(maximum:32)
            default:try decoder.skip(wireType:tag.wireType)
            }
        }
        guard result == 1 else { throw SteamError.depotKeyNotFound(selection.depotID) }
        guard depot == UInt64(selection.depotID),key.count == 32 else { throw SteamError.invalidMessage }
        var manifest=ProtobufEncoder()
        manifest.writeUInt32(fieldNumber:1,value:selection.appID)
        manifest.writeUInt32(fieldNumber:2,value:selection.depotID)
        manifest.writeUInt64(fieldNumber:3,value:selection.manifestID)
        let codeReply=try await session.callServiceMethodWithResult(method:.getManifestRequestCode,body:manifest.data,timeout:15)
        _ = try account(accountID)
        guard codeReply.eresult == 1 else { throw SteamError.manifestFetchFailed("Steam declined access to the selected game version.") }
        decoder=try Self.decoder(codeReply.body);seen=[];var code:UInt64=0
        while let tag=try decoder.readTag() {
            if tag.fieldNumber == 1 {
                // The primary protobuf declares uint64 (varint), not fixed64.
                try Self.field(tag,.varint,&seen);code=try decoder.readVarint()
            } else { try decoder.skip(wireType:tag.wireType) }
        }
        // Zero/absent code is allowed only after an explicit successful reply.
        _ = try account(accountID)
        return SteamAuthorizedDepot(selection:selection,accountID:accountID,key:key,manifestRequestCode:code)
    }
    func cdnAuthorization(for depot: SteamAuthorizedDepot,host: SteamContentHost,
                          now: TimeInterval? = nil) async throws -> SteamCDNAuthorization {
        _ = try account(depot.accountID)
        try await session.ensureConnected();_ = try account(depot.accountID)
        var request=ProtobufEncoder()
        request.writeUInt32(fieldNumber:1,value:depot.selection.depotID)
        request.writeString(fieldNumber:2,value:host.name)
        request.writeUInt32(fieldNumber:3,value:depot.selection.appID)
        let reply=try await session.callServiceMethodWithResult(method:.getCDNAuthToken,body:request.data,timeout:15)
        _ = try account(depot.accountID)
        guard reply.eresult == 1 else { throw SteamError.authenticationFailed("Steam declined content-server authorization.") }
        var decoder=try Self.decoder(reply.body),seen=Set<UInt32>(),token="",expiration:UInt32=0
        while let tag=try decoder.readTag() {
            switch tag.fieldNumber {
            case 1: try Self.field(tag,.lengthDelimited,&seen);token=try decoder.readString(maximum:8192)
            case 2:
                try Self.field(tag,.varint,&seen)
                guard let value=UInt32(exactly:try decoder.readVarint()) else { throw SteamError.invalidMessage }
                expiration=value
            default:try decoder.skip(wireType:tag.wireType)
            }
        }
        _ = try account(depot.accountID)
        return try SteamCDNAuthorization(token:token,expiration:expiration,now:now ?? Date().timeIntervalSince1970)
    }
}
