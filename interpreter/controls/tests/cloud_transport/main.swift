// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662
import Foundation
import CryptoKit
var checks = 0
func check(_ value: @autoclosure () throws -> Bool, _ reason: String) throws { checks += 1; guard try value() else { fatalError(reason) } }
func rejects(_ reason: String, _ body: () throws -> Void) { do { try body(); fatalError(reason) } catch { checks += 1 } }
let raw = Data("cloud save bytes".utf8), sha = Data(Insecure.SHA1.hash(data: Data("cloud save bytes".utf8)))
var file = ProtobufEncoder(); file.writeString(fieldNumber: 1, value: "levels.txt"); file.writeBytes(fieldNumber: 2, value: sha)
file.writeUInt64(fieldNumber: 4, value: UInt64(raw.count))
file.writeTag(fieldNumber: 7, wireType: .varint); file.writeVarint(0)
var list = ProtobufEncoder(); list.writeUInt64(fieldNumber: 1, value: 123); list.writeBytes(fieldNumber: 2, value: file.data)
list.writeString(fieldNumber: 4, value: "%MacAppSupport%/Turing Complete/")
let parsed = try SteamCloudListing.parse(list.data)
try check(parsed.changeNumber == 123 && parsed.files.count == 1, "complete cloud listing")
try check(parsed.files[0].path == "%MacAppSupport%/Turing Complete/levels.txt", "prefix index resolution")
try check(parsed.files[0].sha == sha && parsed.files[0].size == UInt64(raw.count), "cloud hash and size")
var bad = ProtobufEncoder(); bad.writeBytes(fieldNumber: 2, value: file.data)
rejects("invalid prefix index") { _ = try SteamCloudListing.parse(bad.data) }
var info = SteamCloudDownloadInfo(); info.fileSize = UInt64(raw.count); info.rawSize = UInt64(raw.count)
try check(try SteamCloudTransfer.checked(raw, info: info, expectedSHA: sha).get() == raw, "correct SHA1 accepted")
rejects("checksum mismatch") { _ = try SteamCloudTransfer.checked(Data("bad".utf8), info: info, expectedSHA: sha).get() }
try check(SteamCloudTransfer.blockRange(offset: 2, length: 4, fileCount: 8) == 2..<6, "upload block range")
try check(SteamCloudTransfer.blockRange(offset: UInt64.max, length: 2, fileCount: 8) == nil, "overflow rejected")
try check(SteamCloudTransfer.blockRange(offset: 5, length: 4, fileCount: 8) == nil, "past end rejected")
try check(SteamCloudTransfer.blockRange(offset: 0, length: UInt64.max, fileCount: 8) == nil, "length overflow rejected")
try check(SteamCloudTransfer.unzipFirstEntry(Data(), rawSize: 1) == nil, "truncated zip")
var proto = ProtobufEncoder(); proto.writeUInt32(fieldNumber: 1, value: 1444480); proto.writeString(fieldNumber: 2, value: "levels.txt")
let frame = SteamMessageCodec.encodeClientMessage(eMsg: .clientHeartBeat, body: proto.data, steamID: 1, sessionID: 2)
let decoded = try SteamMessageCodec.decode(frame)
try check(decoded.rawEMsg == EMsg.clientHeartBeat.rawValue && decoded.body == proto.data, "actual CM codec roundtrip")
rejects("truncated CM frame") { _ = try SteamMessageCodec.decode(Data([0,1,2])) }
var auth = CAuthentication_BeginAuthSessionViaQR_Request(); auth.deviceFriendlyName = "Turing Complete iPad Cloud"; auth.platformType = 1
try check(!auth.serialize().isEmpty, "normal QR protobuf request")
print("Cloud transport: \(checks) offline protocol, prefix, integrity, bounds and CM codec checks PASS; no login or network used")
