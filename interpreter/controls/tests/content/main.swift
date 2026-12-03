// Independently authored synthetic protocol/crypto fixtures; no Steam account,
// network requests, commercial content, real depot key or private manifest.
import Foundation
import CommonCrypto

var checks = 0
func check(_ value: Bool, _ message: String) {
    guard value else { fatalError(message) }
    checks += 1
}
func rejects(_ message: String, _ body: () throws -> Void) {
    do { try body(); fatalError("Accepted invalid fixture: " + message) }
    catch { checks += 1 }
}
func le(_ value: UInt32) -> Data {
    var word = value.littleEndian
    return Data(bytes: &word, count: 4)
}
func frame(_ magic: UInt32, _ body: Data) -> Data { le(magic) + le(UInt32(body.count)) + body }
func metadata(depot: UInt32 = 42, gid: UInt64 = 99, encrypted: Bool = false) -> Data {
    var encoder = ProtobufEncoder()
    encoder.writeUInt32(fieldNumber: 1, value: depot)
    encoder.writeUInt64(fieldNumber: 2, value: gid)
    encoder.writeUInt32(fieldNumber: 3, value: 1234)
    encoder.writeBool(fieldNumber: 4, value: encrypted)
    encoder.writeUInt64(fieldNumber: 5, value: 123)
    encoder.writeUInt64(fieldNumber: 6, value: 456)
    return encoder.data
}
func chunk(sha: Data = Data(repeating: 0xaa, count: 20), offset: UInt64 = 0,
           original: UInt64 = 5, compressed: UInt64 = 48, wrongCRCWire: Bool = false) -> Data {
    var encoder = ProtobufEncoder()
    encoder.writeBytes(fieldNumber: 1, value: sha)
    if wrongCRCWire { encoder.writeUInt32(fieldNumber: 2, value: 1) }
    else { encoder.writeFixed32(fieldNumber: 2, value: 0x12345678) }
    encoder.writeUInt64(fieldNumber: 3, value: offset)
    encoder.writeUInt64(fieldNumber: 4, value: original)
    encoder.writeUInt64(fieldNumber: 5, value: compressed)
    return encoder.data
}
func file(_ name: String, size: UInt64 = 5, flags: UInt32 = 0,
          contentHash: Data = Data(repeating: 0xbb, count: 20), chunks: [Data]? = nil,
          target: String? = nil) -> Data {
    var encoder = ProtobufEncoder()
    encoder.writeString(fieldNumber: 1, value: name)
    encoder.writeUInt64(fieldNumber: 2, value: size)
    encoder.writeUInt32(fieldNumber: 3, value: flags)
    encoder.writeBytes(fieldNumber: 5, value: contentHash)
    let values = chunks ?? (size == 0 || flags & 0x240 != 0 ? [] : [chunk()])
    for value in values { encoder.writeSubmessage(fieldNumber: 6, value: value) }
    if let target { encoder.writeString(fieldNumber: 7, value: target) }
    return encoder.data
}
func payload(_ files: [Data]) -> Data {
    var encoder = ProtobufEncoder()
    for file in files { encoder.writeSubmessage(fieldNumber: 1, value: file) }
    return encoder.data
}
func signature() -> Data {
    var encoder = ProtobufEncoder()
    // Structure-only placeholder; never presented as a cryptographic signature.
    encoder.writeBytes(fieldNumber: 1, value: Data([0x55]))
    return encoder.data
}
func envelope(_ files: [Data], meta: Data = metadata(), sig: Data? = signature()) -> Data {
    var data = frame(0x71f617d0, payload(files)) + frame(0x1f4812be, meta)
    if let sig { data += frame(0x1b81b817, sig) }
    return data + le(0x32c415ab)
}
func parse(_ data: Data, key: Data? = nil) throws -> DepotManifest {
    try DepotManifest.parse(depotID: 42, manifestGID: 99, data: data, depotKey: key)
}

let key = Data((0..<32).map { UInt8($0) })
// Independently generated with Python cryptography/OpenSSL, IV bytes 0...15.
// This base64 intentionally contains '/', which is valid encrypted name data.
let knownCipher = "Wm4EVwj7cZbwLlU9AsOmkn/wcIu/hOpRzZ4bPVaNRa9SMwjYnP0e4ZrTQ82m4xnK"
let knownName = "Game.app/Contents/MacOS/Main"
check(try SteamContentCipher.filename(knownCipher, encrypted: true, depotKey: key) == knownName, "independent AES vector")
check(try SteamContentCipher.decrypt(Data(base64Encoded: knownCipher)!, depotKey: key) == Data((knownName + "\0").utf8), "AES byte result")
check(try SteamContentCipher.filename("YWJjZA==", encrypted: false, depotKey: key) == "YWJjZA==", "plaintext is not guessed to be encrypted")
rejects("missing key") { _ = try SteamContentCipher.filename(knownCipher, encrypted: true, depotKey: nil) }
rejects("short key") { _ = try SteamContentCipher.decrypt(Data(base64Encoded: knownCipher)!, depotKey: Data(count: 16)) }
rejects("truncated AES block") { _ = try SteamContentCipher.decrypt(Data(base64Encoded: knownCipher)!.dropLast(), depotKey: key) }
rejects("wrong key") { _ = try SteamContentCipher.decrypt(Data(base64Encoded: knownCipher)!, depotKey: Data(repeating: 0xff, count: 32)) }
rejects("empty cipher") { _ = try SteamContentCipher.decrypt(Data(), depotKey: key) }
// Independent no-padding AES encryptions: reject malformed PKCS7 even if a
// platform crypto implementation accepts a malformed final block.
for vector in [
    "Wm4EVwj7cZbwLlU9AsOmklpuBFcI+3GW8C5VPQLDppI=", // zero padding
    "Wm4EVwj7cZbwLlU9AsOmkoRxnBqmyogZrS+bj7HTZtE=", // 17-byte padding
    "Wm4EVwj7cZbwLlU9AsOmkiBiDqQR81ZtnULzqsE55cY="  // mismatched bytes
] {
    rejects("malformed PKCS7") { _ = try SteamContentCipher.decrypt(Data(base64Encoded: vector)!, depotKey: key) }
}
check(try SteamContentCipher.decrypt(Data(base64Encoded: "Wm4EVwj7cZbwLlU9AsOmkunD74qyNFPm8HSc1jbnqI4=")!, depotKey: key).isEmpty, "complete padding block")
check(try SteamContentCipher.decrypt(Data(base64Encoded: "Wm4EVwj7cZbwLlU9AsOmkmK14UOKH501I6wGuCtCXKs=")!, depotKey: key) == Data((0..<15).map { UInt8($0) }), "single padding byte with binary data")


let basic = envelope([file("Game.app/Contents/MacOS/Main", flags: 0x20)])
let manifest = try parse(basic)
check(manifest.depotID == 42 && manifest.manifestGID == 99 && manifest.creationTime == 1234, "framed metadata")
check(manifest.files[0].filename == knownName && manifest.files[0].isExecutable, "Mac name and executable flag")
check(manifest.files[0].contentSHA1 == Data(repeating: 0xbb, count: 20), "content hash preserved")
check(manifest.files[0].chunks[0].uncompressedSize == 5 && manifest.files[0].chunks[0].compressedSize == 48, "protocol original/compressed field order")
check(manifest.totalUncompressedSize == 5 && manifest.totalCompressedSize == 48, "computed totals")
check(manifest.reportedUncompressedSize == 123 && manifest.reportedCompressedSize == 456, "reported totals kept separately")
check(manifest.files[0].chunks[0].shaHex == String(repeating: "aa", count: 20), "chunk ID")
check(manifest.files[0].chunks[0].crc == 0x12345678, "little-endian checksum field")
var sliced = Data([0, 0]) + basic
sliced.removeFirst(2)
check(try parse(sliced).files.count == 1, "sliced Data indexes")
let encrypted = try parse(envelope([file(knownCipher)], meta: metadata(encrypted: true)), key: key)
check(encrypted.files[0].filename == knownName && encrypted.filenamesWereEncrypted, "metadata controls filename decryption")
let encryptedTarget = "Wm4EVwj7cZbwLlU9AsOmkjHatAgCY7LuhIdlpbAaB+k="
let encryptedLink = try parse(envelope([file(knownCipher, size: 0, flags: 0x200, target: encryptedTarget)],
                                      meta: metadata(encrypted: true)), key: key)
check(encryptedLink.files[0].linkTarget == "../Shared", "encrypted link target decoded")
rejects("encrypted list without key") { _ = try parse(envelope([file(knownCipher)], meta: metadata(encrypted: true))) }

rejects("wrong depot") { _ = try parse(envelope([file("x")], meta: metadata(depot: 43))) }
rejects("wrong manifest") { _ = try parse(envelope([file("x")], meta: metadata(gid: 100))) }
rejects("missing metadata") { _ = try parse(frame(0x71f617d0, payload([file("x")])) + frame(0x1b81b817, signature()) + le(0x32c415ab)) }
rejects("missing signature") { _ = try parse(envelope([file("x")], sig: nil)) }
check(try parse(envelope([file("x")], sig: Data())).signature.isEmpty, "SteamKit cache empty signature frame")
rejects("missing end") { _ = try parse(basic.dropLast(4)) }
rejects("trailing bytes") { _ = try parse(basic + Data([0])) }
rejects("unknown frame") { _ = try parse(frame(0x11223344, Data()) + basic) }
rejects("truncated frame") { _ = try parse(le(0x71f617d0) + le(UInt32.max) + Data([0])) }
rejects("duplicate frame") { _ = try parse(frame(0x71f617d0, payload([])) + basic) }
rejects("unframed protobuf") { _ = try parse(payload([file("x")])) }

check(try parse(envelope([file("Game.app/A"), file("Game.app/a")])).files.map(\.filename) == ["Game.app/A", "Game.app/a"], "case-distinct names preserved")
check(try parse(envelope([file("Game.app\\Contents\\MixedCase")])).files[0].filename == "Game.app/Contents/MixedCase", "Steam separators only")
check(try parse(envelope([file("Game.app/Dir/", size: 0, flags: 0x40)])).files[0].filename == "Game.app/Dir", "directory separator")
check(try parse(envelope([file("Game.app/file ", size: 0)])).files[0].filename.hasSuffix(" "), "filename spaces preserved")
check(try parse(envelope([file("Game.app/empty", size: 0, contentHash: Data())])).files[0].size == 0, "empty file")
check(try parse(envelope([file("Game.app/custom", flags: 0x80)])).files[0].requiresClientCustomization, "client customization flag retained")
rejects("duplicate filename") { _ = try parse(envelope([file("x"), file("x")])) }
for path in ["../x", "/x", "C:\\x", "a//b", "a/./b", "a/../b", "a\0b", String(repeating: "a", count: 4097)] {
    rejects("path containment") { _ = try parse(envelope([file(path)])) }
}
rejects("oversized file") { _ = try parse(envelope([file("x", size: UInt64.max, chunks: [])])) }
rejects("short content hash") { _ = try parse(envelope([file("x", contentHash: Data(count: 19))])) }
rejects("missing chunks") { _ = try parse(envelope([file("x", chunks: [])])) }
rejects("short chunk hash") { _ = try parse(envelope([file("x", chunks: [chunk(sha: Data(count: 19))])])) }
rejects("wrong CRC wire type") { _ = try parse(envelope([file("x", chunks: [chunk(wrongCRCWire: true)])])) }
rejects("zero chunk length") { _ = try parse(envelope([file("x", chunks: [chunk(original: 0)])])) }
rejects("zero compressed length") { _ = try parse(envelope([file("x", chunks: [chunk(compressed: 0)])])) }
rejects("chunk length integer overflow") { _ = try parse(envelope([file("x", chunks: [chunk(original: UInt64.max)])])) }
rejects("chunk offset integer overflow") { _ = try parse(envelope([file("x", chunks: [chunk(offset: UInt64.max)])])) }
rejects("chunk exceeds file") { _ = try parse(envelope([file("x", chunks: [chunk(offset: 1)])])) }
rejects("overlapping chunks") { _ = try parse(envelope([file("x", size: 10, chunks: [chunk(), chunk(offset: 4)])])) }
rejects("directory chunks") { _ = try parse(envelope([file("dir", flags: 0x40, chunks: [chunk()])])) }

let framework = [file("Game.app/F.framework/Versions/A/", size: 0, flags: 0x40),
                 file("Game.app/F.framework/Versions/A/F"),
                 file("Game.app/F.framework/Versions/Current", size: 0, flags: 0x240, target: "A"),
                 file("Game.app/F.framework/F", size: 0, flags: 0x200, target: "Versions/Current/F")]
let links = try parse(envelope(framework))
check(links.files[2].isSymlink && !links.files[2].isDirectory, "directory symlink stays a symlink")
check(links.files[3].linkTarget == "Versions/Current/F", "Mac framework link retained")
rejects("link outside root") { _ = try parse(envelope([file("Game.app/link", size: 0, flags: 0x200, target: "../../outside")])) }
rejects("absolute link") { _ = try parse(envelope([file("link", size: 0, flags: 0x200, target: "/outside")])) }
rejects("link without target") { _ = try parse(envelope([file("link", size: 0, flags: 0x200)])) }
rejects("regular file with target") { _ = try parse(envelope([file("file", target: "other")])) }
rejects("file used as parent") { _ = try parse(envelope([file("dir"), file("dir/child")])) }
rejects("symlink used as write parent") { _ = try parse(envelope([file("dir", size: 0, flags: 0x200, target: "real"), file("dir/child")])) }
rejects("symlink cycle") {
    _ = try parse(envelope([file("Game.app/A", size: 0, flags: 0x200, target: "B"),
                           file("Game.app/B", size: 0, flags: 0x200, target: "A")]))
}
rejects("escape after following link before dot-dot") {
    _ = try parse(envelope([file("A/link", size: 0, flags: 0x200, target: "../B"),
                           file("A/escape", size: 0, flags: 0x200, target: "link/../../outside")]))
}
check(try parse(envelope([file("A/link", size: 0, flags: 0x200, target: "../B/C/D"),
                          file("A/alias", size: 0, flags: 0x200, target: "link/../../../ok")])).files.count == 2,
      "dot-dot is interpreted after link expansion")

rejects("protobuf varint overflow") {
    var decoder = ProtobufDecoder(Data(repeating: 0xff, count: 9) + Data([2]))
    _ = try decoder.readVarint()
}
var maximum = ProtobufDecoder(Data(repeating: 0xff, count: 9) + Data([1]))
check(try maximum.readVarint() == UInt64.max, "maximum protobuf integer")
rejects("protobuf field zero") { var decoder = ProtobufDecoder(Data([0])); _ = try decoder.readTag() }
rejects("protobuf field beyond format range") {
    var encoder = ProtobufEncoder(); encoder.writeVarint(UInt64(0x20000000) << 3)
    var decoder = ProtobufDecoder(encoder.data); _ = try decoder.readTag()
}
let fixtureURL=URL(fileURLWithPath:CommandLine.arguments[1])
let chunkFixture=try JSONSerialization.jsonObject(with:Data(contentsOf:fixtureURL)) as! [String:Any]
let plaintext=Data(base64Encoded:chunkFixture["plaintext"] as! String)!
let hashText=chunkFixture["sha1"] as! String
let hash=Data(stride(from:0,to:hashText.count,by:2).map { offset -> UInt8 in
    let start=hashText.index(hashText.startIndex,offsetBy:offset)
    return UInt8(hashText[start..<hashText.index(start,offsetBy:2)],radix:16)!
})
let adler=(chunkFixture["adler"] as! NSNumber).uint32Value
for vector in chunkFixture["cases"] as! [[String:Any]] {
    let data=Data(base64Encoded:vector["data"] as! String)!
    let name=vector["name"] as! String
    if vector["valid"] as! Bool {
        check(try SteamChunkDecoder.decodeDecrypted(data,expectedSize:plaintext.count,sha1:hash,adler:adler) == plaintext,name)
        rejects(name+" wrong SHA1") { _ = try SteamChunkDecoder.decodeDecrypted(data,expectedSize:plaintext.count,sha1:Data(count:20),adler:adler) }
        rejects(name+" wrong Adler") { _ = try SteamChunkDecoder.decodeDecrypted(data,expectedSize:plaintext.count,sha1:hash,adler:adler ^ 1) }
        rejects(name+" wrong length") { _ = try SteamChunkDecoder.decodeDecrypted(data,expectedSize:plaintext.count+1,sha1:hash,adler:adler) }
    } else {
        rejects(name) { _ = try SteamChunkDecoder.decodeDecrypted(data,expectedSize:plaintext.count,sha1:hash,adler:adler) }
    }
}
let encryptedChunk=Data(base64Encoded:chunkFixture["encrypted_vzstd"] as! String)!
let descriptor=DepotManifest.ChunkEntry(sha:hash,crc:adler,offset:0,
    compressedSize:UInt32(encryptedChunk.count),uncompressedSize:UInt32(plaintext.count))
check(try SteamChunkDecoder.process(encryptedChunk,depotKey:key,chunk:descriptor) == plaintext,"encrypted zstd complete pipeline")
rejects("ciphertext transport length") { _ = try SteamChunkDecoder.process(encryptedChunk.dropLast(16),depotKey:key,chunk:descriptor) }
for size in [0,Int(DepotManifest.maximumChunkBytes)+1] {
    rejects("chunk output bound") { _ = try SteamChunkDecoder.decodeDecrypted(Data([1]),expectedSize:size,sha1:hash,adler:adler) }
}
rejects("chunk hash length") { _ = try SteamChunkDecoder.decodeDecrypted(plaintext,expectedSize:plaintext.count,sha1:Data(count:19),adler:adler) }
print("Steam content: \(checks) synthetic AES, framed identity, Mac case/link, chunk decode/integrity and malformed/bounds checks PASS")
