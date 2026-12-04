// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662
import Foundation

var checks = 0
func check(_ value: @autoclosure () throws -> Bool, _ reason: String) throws {
    checks += 1; guard try value() else { fatalError(reason) }
}
func rejects(_ reason: String, _ body: () throws -> Void) {
    do { try body(); fatalError("Expected rejection: " + reason) } catch { checks += 1 }
}
let root = URL(fileURLWithPath: CommandLine.arguments[1]).resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
let fm = FileManager.default
try fm.createDirectory(at: root, withIntermediateDirectories: true)
let original = ["levels.txt": Data("local-levels".utf8), "schematics/日本語/circuit.data": Data([0,1,2,255]),
                "schematics/local-only/circuit.data": Data("keep".utf8), "settings.txt": Data("audio-muted".utf8), "schematics/local-only/local.txt": Data("local editor state".utf8)]
func fixture(_ name: String) throws -> (game: URL, store: URL) {
    let base = root.appendingPathComponent(name), game = base.appendingPathComponent("Turing Complete")
    try TCCloudStore.writeFiles(original, root: game)
    return (game, base.appendingPathComponent("TCCloud"))
}

for unsafe in ["/levels.txt", "../levels.txt", "schematics/../circuit.data", "schematics//circuit.data", "schematics/a/../../levels.txt", "C:/levels.txt", "schematics/a\\b/circuit.data", "schematics/.hidden/circuit.data", "schematics/a\n/circuit.data"] {
    try check(!TCCloudStore.allowed(unsafe), "unsafe path")
}
try check(!TCCloudStore.allowed("settings.txt"), "settings excluded")
try check(!TCCloudStore.allowed("schematics/a/local.txt"), "device editor state excluded")
try check(TCCloudStore.localPath("%MacAppSupport%/Turing Complete/levels.txt") == "levels.txt", "Mac root")
try check(TCCloudStore.localPath("%WinAppData%Turing Complete/schematics/a/circuit.data") == "schematics/a/circuit.data", "Windows root")
for root in ["SteamCloudDocuments", "WinAppDataRoaming", "WinAppDataLocal"] {
    try check(TCCloudStore.localPath("%\(root)%Turing Complete/levels.txt") == "levels.txt", "Steam Windows root without separator")
    try check(TCCloudStore.localPath("%\(root)%/Turing Complete/schematics/a/circuit.data") == "schematics/a/circuit.data", "Steam Windows root with separator")
    try check(TCCloudStore.localPath("%\(root)%/Turing Complete/../levels.txt") == nil, "Windows traversal rejected")
    try check(TCCloudStore.localPath("%\(root)%/Turing Complete/settings.txt") == nil, "Windows settings excluded")
    try check(TCCloudStore.localPath("%\(root)%/Other Game/levels.txt") == nil, "other game excluded")
}
try check(TCCloudStore.localPath("%MacAppSupport%/Other Game/levels.txt") == nil, "other game rejected")
try check(TCCloudStore.localPath("%MacAppSupport%/Turing Complete/../levels.txt") == nil, "remote traversal rejected")
try check(TCCloudStore.localPath("%MacAppSupport%/Turing Complete/settings.txt") == nil, "remote settings excluded")
try check(TCCloudSnapshot.hash(Data("abc".utf8)) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", "SHA256")

let a = try fixture("normal")
let before = try TCCloudStore.capture(a.game)
try check(before.files.count == 3, "only progress snapshot")
try check(try TCCloudStore.capture(URL(fileURLWithPath: a.game.path + "/", isDirectory: true)) == before, "directory URL spelling retains first filename character")
let temporaryRoot = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("TCCloud-test-" + UUID().uuidString, isDirectory: true)
try TCCloudStore.writeFiles(original, root: temporaryRoot)
try check(try TCCloudStore.capture(temporaryRoot) == before, "real Apple system temporary-root alias")
print("System temporary root standardized/resolved spellings differ: \(temporaryRoot.standardizedFileURL.path != temporaryRoot.resolvingSymlinksInPath().path)")
let incoming = ["levels.txt": Data("cloud-levels".utf8), "schematics/cloud-only/circuit.data": Data("cloud-circuit".utf8)]
try TCCloudStore.stage(incoming, expected: before, account: "1", store: a.store)
let pendingURL = a.store.appendingPathComponent("pending.json")
let pendingBytes = try Data(contentsOf: pendingURL)
let pending = try JSONDecoder().decode(TCCloudPending.self, from: pendingBytes)
rejects("existing pending copy") { try TCCloudStore.stage(incoming, expected: before, account: "1", store: a.store) }
try check(try Data(contentsOf: pendingURL) == pendingBytes, "pending preserved")
try check(try TCCloudStore.capture(a.game, savesOnly: false).files == original, "staging never changes game")
try TCCloudStore.recoverInterrupted(game:a.game,store:a.store)
try check(try TCCloudStore.capture(a.game,savesOnly:false).files == original,"early file-only recovery does not apply a queued download")
try check(fm.fileExists(atPath:a.store.appendingPathComponent("pending.json").path),"queued download waits for fresh account comparison")
try check(try TCCloudStore.applyPending(game: a.game, store: a.store), "apply at startup")
let applied = try TCCloudStore.capture(a.game, savesOnly: false)
try check(applied.files["levels.txt"] == incoming["levels.txt"], "cloud progress applied")
try check(applied.files["settings.txt"] == original["settings.txt"], "settings preserved")
try check(applied.files["schematics/local-only/local.txt"] == original["schematics/local-only/local.txt"], "editor state preserved")
try check(applied.files["schematics/local-only/circuit.data"] == original["schematics/local-only/circuit.data"], "local-only circuit preserved")
try check(try TCCloudStore.capture(a.store.appendingPathComponent("backup-" + pending.id), savesOnly: false).files == original, "complete original backup")
try check(try !TCCloudStore.applyPending(game: a.game, store: a.store), "no replay")

let b = try fixture("changed")
try TCCloudStore.stage(incoming, expected: try TCCloudStore.capture(b.game), account: "1", store: b.store)
try Data("newer-local".utf8).write(to: b.game.appendingPathComponent("levels.txt"))
rejects("late local change") { _ = try TCCloudStore.applyPending(game: b.game, store: b.store) }
try check(try Data(contentsOf: b.game.appendingPathComponent("levels.txt")) == Data("newer-local".utf8), "late progress retained")
try check(fm.fileExists(atPath: b.store.appendingPathComponent("pending.json").path), "held download retained")

let c = try fixture("corrupt-stage")
try TCCloudStore.stage(incoming, expected: try TCCloudStore.capture(c.game), account: "1", store: c.store)
let cp = try JSONDecoder().decode(TCCloudPending.self, from: Data(contentsOf: c.store.appendingPathComponent("pending.json")))
try Data("tampered".utf8).write(to: c.store.appendingPathComponent(cp.id + "/levels.txt"))
rejects("staging checksum") { _ = try TCCloudStore.applyPending(game: c.game, store: c.store) }
try check(try TCCloudStore.capture(c.game, savesOnly: false).files == original, "corruption retains game")

let d = try fixture("interrupted")
try TCCloudStore.stage(incoming, expected: try TCCloudStore.capture(d.game), account: "1", store: d.store)
let dpBytes = try Data(contentsOf: d.store.appendingPathComponent("pending.json"))
let dp = try JSONDecoder().decode(TCCloudPending.self, from: dpBytes)
try dpBytes.write(to: d.store.appendingPathComponent("transaction.json"))
try fm.moveItem(at: d.game, to: d.store.appendingPathComponent("backup-" + dp.id))
rejects("interrupted swap is held after recovery") { _ = try TCCloudStore.applyPending(game: d.game, store: d.store) }
try check(try TCCloudStore.capture(d.game, savesOnly: false).files == original, "interrupted swap restores complete original")

let e = try fixture("links")
let outside = root.appendingPathComponent("outside.txt"); try Data("outside".utf8).write(to: outside)
try fm.createSymbolicLink(at: e.game.appendingPathComponent("schematics/link"), withDestinationURL: root)
rejects("linked directory") { _ = try TCCloudStore.capture(e.game) }
try check(try Data(contentsOf: outside) == Data("outside".utf8), "outside untouched")
let rootLink = root.appendingPathComponent("game-root-link")
try fm.createSymbolicLink(at: rootLink, withDestinationURL: a.game)
rejects("linked game root remains rejected") { _ = try TCCloudStore.capture(rootLink) }

let f = try fixture("bad-record")
try fm.createDirectory(at: f.store, withIntermediateDirectories: true)
let corrupt = Data("{unreadable".utf8); try corrupt.write(to: f.store.appendingPathComponent("pending.json"))
rejects("invalid record") { _ = try TCCloudStore.applyPending(game: f.game, store: f.store) }
try check(try Data(contentsOf: f.store.appendingPathComponent("pending.json")) == corrupt, "bad record preserved")
try check(try TCCloudStore.capture(f.game, savesOnly: false).files == original, "bad record preserves all saves")
var invalid = pending; invalid.id = "../../elsewhere"
rejects("transaction id traversal") { try TCCloudStore.validate(invalid) }
invalid = pending; invalid.version = 2
rejects("future version") { try TCCloudStore.validate(invalid) }
invalid = pending; invalid.account = "0"
rejects("zero account") { try TCCloudStore.validate(invalid) }
invalid = pending; invalid.incoming.append(invalid.incoming[0])
rejects("duplicate manifest") { try TCCloudStore.validate(invalid) }
invalid = pending; invalid.incoming[0].size = TCCloudStore.maxFile + 1
rejects("file bound") { try TCCloudStore.validate(invalid) }
invalid = pending; invalid.incoming[0].path = "settings.txt"
rejects("settings in manifest") { try TCCloudStore.validate(invalid) }
let orderedProgress=Data("\"fixture_a\",true,\"Default\",\n\"fixture_b\",false,\"Custom\",\n".utf8)
let reorderedProgress=Data("\"fixture_b\",false,\"Custom\",\r\n\"fixture_a\",true,\"Default\",\r\n".utf8)
try check(TCProgressRows.equivalent(orderedProgress,reorderedProgress),"record order and CRLF preserve the same progress")
try check(!TCProgressRows.equivalent(orderedProgress,Data("\"fixture_a\",false,\"Default\",\n\"fixture_b\",false,\"Custom\",\n".utf8)),"changed completion is a real conflict")
try check(!TCProgressRows.equivalent(orderedProgress,Data("\"fixture_a\",true,\"Other\",\n\"fixture_b\",false,\"Custom\",\n".utf8)),"profile changes remain conflicts")
for invalid in ["\"fixture_a\",true,\"Default\",\n\"fixture_a\",false,\"Other\",\n",
                "\"fixture_a\",true,\"Default\",\n\n", "unknown format", "\"../fixture\",true,\"Default\",\n",
                "\"fixture_a\",true,\"Escaped\\\"name\",\n"] {
    try check(!TCProgressRows.equivalent(Data(invalid.utf8),Data(invalid.utf8)),"unknown or ambiguous progress falls back to byte comparison")
}
try check(!TCProgressRows.equivalent(orderedProgress,Data("\"fixture_a\",true,\"Default\",\n".utf8)),"missing records remain conflicts")
try check(!TCProgressRows.equivalent(Data([0xff]),Data([0xff])),"invalid UTF8 is not normalized")
try check(!TCProgressRows.equivalent(Data(repeating:0,count:1024*1024+1),orderedProgress),"normalization has a bounded file size")
let tooManyProgress=Data((0..<2049).map { "\"fixture_\($0)\",true,\"Default\",\n" }.joined().utf8)
try check(!TCProgressRows.equivalent(tooManyProgress,tooManyProgress),"normalization has a bounded record count")
try check(TCProgressRows.equivalent(Data("\"fixture_a\",true,\"個人配置\",\n".utf8),Data("\"fixture_a\",true,\"個人配置\",\r\n".utf8)),"recognized Unicode profile preserves its exact row")
try check(!TCProgressRows.equivalent(Data("\"fixture_a\",true,\"Café\",\n".utf8),Data("\"fixture_a\",true,\"Cafe\u{301}\",\n".utf8)),"profile payload bytes are not silently Unicode-normalized")
print("Cloud store: \(checks) mapping, backup, staging, conflict, integrity and interrupted-swap checks PASS")
