// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662
import Foundation
import CoreGraphics

var checks = 0
func check(_ test: @autoclosure () -> Bool, _ message: String) { checks += 1; precondition(test(), message) }
var events: [TCPadEvent] = []
let pad = TCTouchpadLogic { events.append($0) }
pad.update([CGPoint(x: 20, y: 20)], time: 0)
pad.update([], time: 0.1)
check(events == [.button(0, true), .button(0, false)], "one finger tap")
events = []
pad.update([CGPoint(x: 0, y: 0)], time: 1)
pad.update([CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 100)], time: 1.01)
check(events.isEmpty, "second finger must not jump cursor")
pad.update([], time: 1.1)
check(events == [.button(1, true), .button(1, false)], "two finger tap")
events = []
pad.update([.zero], time: 2)
pad.update([CGPoint(x: 30, y: -10)], time: 2.1)
pad.update([], time: 2.2)
check(events == [.move(30, -10)], "movement is not a click")
events = []
pad.update([CGPoint(x: 1200, y: 800)], time: 2.3)
check(events.isEmpty, "full-screen first contact does not teleport cursor")
pad.update([CGPoint(x: 1230, y: 790)], time: 2.4)
pad.update([], time: 2.5)
check(events == [.move(30, -10)], "full-screen movement is independent of contact origin")
events = []
pad.update([CGPoint(x: 300, y: 200)], time: 2.6)
check(events.isEmpty, "lift and rebase never moves cursor")
pad.cancel()
events = []
pad.update([.zero, CGPoint(x: 10, y: 10)], time: 3)
pad.update([CGPoint(x: 20, y: 30), CGPoint(x: 30, y: 40)], time: 3.1)
pad.update([], time: 3.2)
check(events == [.scroll(20, 30)], "two finger scroll is not a click")
events = []
pad.update([.zero], time: 4)
pad.longPress(time: 4.2)
check(events.isEmpty, "long press threshold")
pad.longPress(time: 4.36)
pad.update([CGPoint(x: 25, y: 5)], time: 4.4)
pad.update([], time: 4.5)
check(events == [.button(0, true), .move(25, 5), .button(0, false)], "hold-drag releases")
events = []
pad.update([.zero], time: 5); pad.longPress(time: 5.36); pad.cancel(); pad.cancel()
check(events == [.button(0, true), .button(0, false)], "cancel is balanced and idempotent")
events = []
pad.update([.zero], time: 6); pad.update([], time: 6.1, cancelled: true)
check(events.isEmpty, "cancelled tap never clicks")
pad.update([.zero], time: 7); pad.longPress(time: 7.36)
pad.update([.zero, CGPoint(x: 10, y: 10)], time: 7.4); pad.cancel()
check(events == [.button(0, true), .button(0, false)], "second finger ends drag")

var keys: [BCDTouchEvent] = []
let press = BCDTouchPress(action: .key(0x11), diameter: 64, send: { keys.append($0) })
press.begin(); press.begin(); press.end(); press.end()
check(keys == [.key(0x11, down: true), .key(0x11, down: false)], "duplicate begin/end")
keys = []; press.latches = true; press.begin(); press.lift()
check(keys == [.key(0x11, down: true)], "tap to hold")
press.begin(); press.lift(); press.end()
check(keys == [.key(0x11, down: true), .key(0x11, down: false)], "second press releases latch")
keys = []; press.begin(); press.lift(); press.rebind(.mouseRight)
check(keys.last == .key(0x11, down: false), "rebind releases old key")
check(BCDTouchGeometry.windowTakes(CGPoint(x: 0, y: 0), own: nil, diameter: 64), "button center")
check(!BCDTouchGeometry.windowTakes(CGPoint(x: 31, y: 31), own: nil, diameter: 64), "transparent corner passes through")

let url = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("layouts.json")
let item = BCDTouchItem(id: UUID(), x: 0.5, y: 0.8, scale: 1.2, action: .mouseRight,
    customShape: .rectangle(aspect: 2), customText: "Right", latch: true)
var doc = TCLayoutDocument(items: [item], profiles: [.init(id: "user1", name: "Circuit", items: [item])], activeID: "user1", visible: true)
try TCLayoutStore.write(doc, to: url)
let roundtrip = try TCLayoutStore.read(url)
check(roundtrip == doc, "full layout roundtrip")
check(roundtrip.gridSnap == nil, "old layout defaults preserve grid preference")
check(roundtrip.fullScreenTrackpad == nil, "legacy document retains optional default")
var fullScreenDoc = doc; fullScreenDoc.fullScreenTrackpad = true; fullScreenDoc.gridSnap = true
let fullScreenRoundtrip = try JSONDecoder().decode(TCLayoutDocument.self, from: JSONEncoder().encode(fullScreenDoc))
check(fullScreenRoundtrip == fullScreenDoc, "full-screen option roundtrip preserves layout")
let original = try Data(contentsOf: url)
doc.opacity = 0.4
try TCLayoutStore.write(doc, to: url)
let backup = try Data(contentsOf: url.appendingPathExtension("backup"))
check(backup == original, "previous valid file retained")
let current = try Data(contentsOf: url)
func rejected(_ invalid: TCLayoutDocument, _ name: String) {
    do { try TCLayoutStore.write(invalid, to: url); preconditionFailure(name) } catch { checks += 1 }
    check((try? Data(contentsOf: url)) == current, "invalid data must preserve current file")
}
var invalid = doc; invalid.version = 2; rejected(invalid, "future version")
invalid = doc; invalid.items[0].x = .nan; rejected(invalid, "NaN position")
invalid = doc; invalid.items.append(item); rejected(invalid, "duplicate control")
invalid = doc; invalid.items[0].action = .pad("A"); rejected(invalid, "unsupported controller")
invalid = doc; invalid.items[0].scale = 999; rejected(invalid, "out of range size")
invalid = doc; invalid.activeID = "missing"; rejected(invalid, "missing active profile")
let corrupt = Data("{broken".utf8)
try corrupt.write(to: url)
do { try TCLayoutStore.write(doc, to: url); preconditionFailure("unreadable file must not be overwritten") } catch { checks += 1 }
let retained = try Data(contentsOf: url)
check(retained == corrupt, "corrupt source retained")
// The real editor geometry: shared deltas, bounds, BCD edge/centre guides,
// optional grid, joystick membership and locked controls.
func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.000001 }
var editA = BCDTouchItem(id: UUID(), x: 0.2, y: 0.2, scale: 0.8, action: .keyStick(.wasd))
var editB = BCDTouchItem(id: UUID(), x: 0.4, y: 0.4, scale: 1.2, action: .mouseLeft)
let selectedGroup: Set<UUID> = [editA.id, editB.id]
var origins = [editA.id: CGPoint(x: editA.x, y: editA.y), editB.id: CGPoint(x: editB.x, y: editB.y)]
let translated = TCEditorGeometry.move([editA, editB], selected: selectedGroup, origins: origins,
    anchor: editA.id, delta: CGSize(width: 100, height: 50), screen: CGSize(width: 1000, height: 500), layoutScale: 1)
check(near(translated.items[0].x, 0.3) && near(translated.items[1].x, 0.5), "joystick and button move as one group")
check(near(translated.items[0].y, 0.3) && near(translated.items[1].y, 0.5), "group relative spacing preserved")
let edge = TCEditorGeometry.move([editA, editB], selected: selectedGroup, origins: origins,
    anchor: editA.id, delta: CGSize(width: 900, height: 0), screen: CGSize(width: 1000, height: 1000), layoutScale: 1)
check(near(edge.items[1].x, 0.97) && near(edge.items[1].x - edge.items[0].x, 0.2), "clamp common delta at screen edge")
editA.x = 0; editB.x = 1
origins = [editA.id: CGPoint(x: editA.x, y: editA.y), editB.id: CGPoint(x: editB.x, y: editB.y)]
let spanning = TCEditorGeometry.move([editA, editB], selected: selectedGroup, origins: origins,
    anchor: editA.id, delta: CGSize(width: 50, height: 10), screen: CGSize(width: 1000, height: 1000), layoutScale: 1)
check(spanning.items[0].x == 0 && spanning.items[1].x == 1, "legacy full-width group preserves spacing without invalid bounds")
editA.x = 0.213; editA.y = 0.221; editB.x = 0.413; editB.y = 0.421
origins = [editA.id: CGPoint(x: editA.x, y: editA.y), editB.id: CGPoint(x: editB.x, y: editB.y)]
let gridded = TCEditorGeometry.move([editA, editB], selected: selectedGroup, origins: origins,
    anchor: editA.id, delta: CGSize(width: 31, height: 13), screen: CGSize(width: 1000, height: 1000), layoutScale: 1, grid: 20)
check(near(gridded.items[0].x, 0.24) && near(gridded.items[0].y, 0.24), "anchor snaps to visible 20pt grid")
check(near(gridded.items[1].x - gridded.items[0].x, 0.2) && near(gridded.items[1].y - gridded.items[0].y, 0.2), "grid keeps group spacing")
editA.x = 0.2; editA.y = 0.2; editA.scale = 1
var fixed = BCDTouchItem(id: UUID(), x: 0.4, y: 0.2, scale: 1, action: .key(32))
let one: Set<UUID> = [editA.id]; let oneOrigin = [editA.id: CGPoint(x: 0.2, y: 0.2)]
let aligned = TCEditorGeometry.move([editA, fixed], selected: one, origins: oneOrigin,
    anchor: editA.id, delta: CGSize(width: 194, height: 0), screen: CGSize(width: 1000, height: 1000), layoutScale: 1)
check(near(aligned.items[0].x, fixed.x) && aligned.alignmentX != nil, "nearby edges and centres snap with guide")
fixed.y = 0.9
let far = TCEditorGeometry.move([editA, fixed], selected: one, origins: oneOrigin,
    anchor: editA.id, delta: CGSize(width: 194, height: 0), screen: CGSize(width: 1000, height: 1000), layoutScale: 1)
check(near(far.items[0].x, 0.394) && far.alignmentX == nil, "distant controls do not attract drag")
editA.scale = 0.8; editB.scale = 1.2
var locked = fixed; locked.locked = true; locked.scale = 2
let scaleGroup: Set<UUID> = [editA.id, editB.id, locked.id]
let resized = TCEditorGeometry.resize([editA, editB, locked], selected: scaleGroup, average: 1.5)
check(near(resized[0].scale, 1.2) && near(resized[1].scale, 1.8), "group size keeps original scale ratios")
check(resized[2] == locked, "locked control cannot be resized")
let lockedMove = TCEditorGeometry.move([locked], selected: [locked.id], origins: [locked.id: CGPoint(x: locked.x, y: locked.y)],
    anchor: locked.id, delta: CGSize(width: 50, height: 50), screen: CGSize(width: 1000, height: 1000), layoutScale: 1)
check(lockedMove.items == [locked], "locked controls cannot move through geometry adapter")
check(TCEditorGeometry.resize([editA, editB], selected: selectedGroup, average: .nan) == [editA, editB], "invalid size preserves layout")
keys=[];press.rebind(.mouseMiddle);press.begin();press.lift();press.end()
check(keys == [.mouse(BCDTouchEvent.middleDown),.mouse(BCDTouchEvent.middleUp)],"middle mouse latch releases normally")
check(BCDTouchNames.title(.mouseMiddle) == "Middle click","middle mouse editor name")
var middleItem=item;middleItem.action = .mouseMiddle
let middleDoc=TCLayoutDocument(items:[middleItem],profiles:[],activeID:"builtin.turing",visible:true)
try TCLayoutStore.validate(middleDoc)
let middleRoundtrip=try JSONDecoder().decode(TCLayoutDocument.self,from:JSONEncoder().encode(middleDoc))
check(middleRoundtrip == middleDoc,"middle mouse binding persists with size/label/latch")
// Shared library round trips three independent, named layouts and middle click.
func syncCheck(_ test: @autoclosure () throws -> Bool, _ message: String) throws {
    let result = try test(); check(result, message)
}
let three = (1...3).map { TCLayoutProfile(id: "layout-\($0)", name: "Device \($0)", items: [middleItem]) }
let library = TCLayoutLibrary(profiles: three)
try syncCheck(try TCLayoutLibrary.decode(library.encoded()) == library, "three named independent layouts roundtrip")
let emptyLibrary = TCLayoutLibrary(profiles: [])
try syncCheck(try TCLayoutLibrary.merge(base: emptyLibrary, local: library, remote: emptyLibrary) == library, "initial sync keeps three layouts")
var here = library, there = library
here.profiles[0].name = "Phone"; there.profiles[1].name = "iPad"
let combined = try TCLayoutLibrary.merge(base: library, local: here, remote: there)
check(combined.profiles[0].name == "Phone" && combined.profiles[1].name == "iPad", "different device edits merge")
there.profiles[0].name = "Other phone"
let conflict = try TCLayoutLibrary.merge(base: library, local: here, remote: there)
check(conflict.profiles.count == 4 && conflict.profiles.contains { $0.name == "Other phone (conflict)" }, "same-layout conflict preserves both versions")
try syncCheck(try TCLayoutLibrary.merge(base: conflict, local: conflict, remote: conflict) == conflict, "conflict copy does not multiply on unchanged sync")
here = library; here.profiles.removeFirst()
try syncCheck(try TCLayoutLibrary.merge(base: library, local: here, remote: library).profiles.count == 2, "single device deletion propagates")
there = library; there.profiles[0].name = "Edited while deleted"
let deletedConflict = try TCLayoutLibrary.merge(base: library, local: here, remote: there)
check(deletedConflict.profiles.count == 3 && deletedConflict.profiles.contains { $0.name == "Edited while deleted (conflict)" }, "remote edit is preserved across local deletion")
let capacity = TCLayoutLibrary(profiles: (0..<32).map { TCLayoutProfile(id: "capacity-\($0)", name: "\($0)", items: []) })
let extra = TCLayoutLibrary(profiles: [.init(id: "extra", name: "Extra", items: [])])
do { _ = try TCLayoutLibrary.merge(base: emptyLibrary, local: capacity, remote: extra); preconditionFailure("capacity must not drop a layout") } catch { checks += 1 }
var futureLibrary = library; futureLibrary.version = 999
do { _ = try TCLayoutLibrary.decode(JSONEncoder().encode(futureLibrary)); preconditionFailure("unknown version") } catch { checks += 1 }
let syncFolder = url.deletingLastPathComponent().appendingPathComponent("sync-folder")
try FileManager.default.createDirectory(at: syncFolder, withIntermediateDirectories: true)
let syncBackup = url.deletingLastPathComponent().appendingPathComponent("sync-previous.json")
let syncFile = syncFolder.appendingPathComponent("TuringComplete-layouts-v1.json")
let unrelated = syncFolder.appendingPathComponent("unrelated.json")
try Data("unrelated user document".utf8).write(to: unrelated)
let firstSync = try TCLayoutSyncStore.exchange(folder: syncFolder, backup: syncBackup, base: emptyLibrary, local: library)
let sharedFirst = try TCLayoutLibrary.decode(Data(contentsOf: syncFile))
check(firstSync == library && sharedFirst == library, "coordinated first file creation")
let secondSync = try TCLayoutSyncStore.exchange(folder: syncFolder, backup: syncBackup, base: library, local: there)
let backedLibrary = try TCLayoutLibrary.decode(Data(contentsOf: syncBackup))
check(secondSync == there && backedLibrary == library, "coordinated update retains previous valid copy")
try syncCheck(try Data(contentsOf: unrelated) == Data("unrelated user document".utf8), "sync leaves unrelated folder contents untouched")
try corrupt.write(to: syncFile)
do { _ = try TCLayoutSyncStore.exchange(folder: syncFolder, backup: syncBackup, base: there, local: library); preconditionFailure("invalid shared document must not be replaced") } catch { checks += 1 }
try syncCheck(try Data(contentsOf: syncFile) == corrupt, "invalid shared bytes preserved")
try FileManager.default.removeItem(at: syncFile)
do { _ = try TCLayoutSyncStore.exchange(folder: syncFolder, backup: syncBackup, base: library, local: library); preconditionFailure("missing shared file must not erase local library") } catch { checks += 1 }
var thinFixture = Data(repeating:0,count:32)
thinFixture.replaceSubrange(0..<12,with:[0xcf,0xfa,0xed,0xfe,0x0c,0,0,1,0,0,0,0])
try syncCheck(try TCMachOInput.arm64(thinFixture) == thinFixture, "ordinary thin ARM64 input")
func fatFixture(wide: Bool, duplicate: Bool = false) -> Data {
    let count = duplicate ? 2 : 1, stride = wide ? 32 : 20
    var bytes = Data(repeating:0,count:128)
    bytes.replaceSubrange(0..<8,with:[0xca,0xfe,0xba,wide ? 0xbf : 0xbe,0,0,0,UInt8(count)])
    for i in 0..<count {
        let p = 8+i*stride
        bytes.replaceSubrange(p..<p+8,with:[1,0,0,0x0c,0,0,0,0])
        bytes[p+(wide ? 15 : 11)] = 96
        bytes[p+(wide ? 23 : 15)] = 32
    }
    bytes.replaceSubrange(96..<128,with:thinFixture);return bytes
}
for wide in [false,true] {
    try syncCheck(try TCMachOInput.arm64(fatFixture(wide:wide)) == thinFixture, "bounded universal ARM64 slice")
    do { _ = try TCMachOInput.arm64(fatFixture(wide:wide,duplicate:true)); preconditionFailure("ambiguous ARM slice") } catch { checks += 1 }
    var malformed = fatFixture(wide:wide); malformed[wide ? 23 : 19] = 255
    do { _ = try TCMachOInput.arm64(malformed); preconditionFailure("out-of-range slice") } catch { checks += 1 }
}
for size in [0,4,7,20,31] {
    do { _ = try TCMachOInput.arm64(Data(thinFixture.prefix(size))); preconditionFailure("truncated image") } catch { checks += 1 }
}
var arm64eFixture = thinFixture; arm64eFixture[8] = 2
do { _ = try TCMachOInput.arm64(arm64eFixture); preconditionFailure("untested subtype") } catch { checks += 1 }
for (source,destination) in [
    ("/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit","@executable_path/Frameworks/AppKitShim.framework/AppKitShim"),
    ("/System/Library/Frameworks/Foundation.framework/Versions/C/Foundation","/System/Library/Frameworks/Foundation.framework/Foundation"),
    ("/System/Library/Frameworks/IOKit.framework/Versions/A/IOKit","/System/Library/Frameworks/IOKit.framework/Versions/A/IOKit"),
    ("/System/Library/Frameworks/IOKit.framework/IOKit","/System/Library/Frameworks/IOKit.framework/Versions/A/IOKit"),
    ("@rpath/game_engine.dylib","@executable_path/Frameworks/game_engine.dylib"),
    ("@loader_path/libsteam_api.dylib","@executable_path/Frameworks/libsteam_api.dylib"),
    ("/usr/lib/libSystem.B.dylib","/usr/lib/libSystem.B.dylib"),
    ("@rpath/unknown.dylib","@rpath/unknown.dylib"),
    ("/System/Library/Frameworks/Foo.framework/Versions/A/Other","/System/Library/Frameworks/Foo.framework/Versions/A/Other")
] {
    check(TCConversionPaths.destination(source) == destination, "public dependency path mapping")
}
func dependencyFixture(_ path: String) -> Data {
    let text = Array(path.utf8)+[0], size = (24+text.count+7)/8*8
    var bytes = thinFixture+Data(repeating:0,count:size)
    func word(_ p: Int, _ n: Int) { for i in 0..<4 { bytes[p+i] = UInt8(truncatingIfNeeded:n>>(8*i)) } }
    word(16,1);word(20,size);word(32,0xc);word(36,size);word(40,24)
    bytes.replaceSubrange(56..<56+text.count,with:text);return bytes
}
let pathFixture = dependencyFixture("@rpath/compile.dylib")
let pathPlan = try TCConversionPaths.mappings(pathFixture)
check(pathPlan.count == 1 && pathPlan[0].1 == "@executable_path/Frameworks/compile.dylib", "bounded dependency command plan")
for offset in [16,20,36,40] {
    var malformed = pathFixture; malformed.replaceSubrange(offset..<offset+4,with:[255,255,255,255])
    do { _ = try TCConversionPaths.mappings(malformed); preconditionFailure("malformed dependency command") } catch { checks += 1 }
}
let pinchOriginals = [editA.id:0.8,editB.id:1.2]
let pinched = TCEditorGeometry.magnify([editA,editB,locked],originals:pinchOriginals,factor:1.5)
check(near(pinched[0].scale,1.2) && near(pinched[1].scale,1.8) && pinched[2] == locked,"pinch scales snapshot and preserves locked control")
let clampedPinch = TCEditorGeometry.magnify(pinched,originals:pinchOriginals,factor:100)
check(near(clampedPinch[1].scale,BCDTouchGeometry.scaleRange.upperBound) && near(clampedPinch[0].scale/clampedPinch[1].scale,2.0/3.0),"pinch clamps whole group without losing scale ratios")
check(TCEditorGeometry.magnify(pinched,originals:pinchOriginals,factor:1) == [editA,editB,locked],"pinch cancellation restores original sizes")
check(TCEditorGeometry.magnify(pinched,originals:pinchOriginals,factor:.nan) == pinched,"invalid pinch preserves controls")
let copies = TCEditorGeometry.duplicate([editA,editB,locked],selected:[editA.id,editB.id],screen:CGSize(width:1000,height:1000),layoutScale:1,grid:true)!
check(Array(copies.items.prefix(3)) == [editA,editB,locked],"duplicate preserves every original")
check(copies.selected.count == 2 && Set(copies.items.map(\.id)).count == 5 && copies.selected.isDisjoint(with:[editA.id,editB.id,locked.id]),"duplicate creates and selects independent IDs")
var copiedA = copies.items[3];copiedA.id = editA.id;copiedA.x = editA.x;copiedA.y = editA.y
check(copiedA == editA && copies.items[3].x != editA.x,"duplicate preserves action and appearance and offsets the new copy")
let fullControls = (0..<64).map { _ in BCDTouchItem(id:UUID(),x:0.5,y:0.5,scale:1,action:.mouseMiddle) }
check(TCEditorGeometry.duplicate(fullControls,selected:[fullControls[0].id],screen:CGSize(width:1000,height:1000),layoutScale:1,grid:false) == nil,"duplicate at capacity is all-or-nothing")
check(TCBindingLookup.loaderProvided(name:"dyld_stub_binder",library:"/usr/lib/libSystem.B.dylib",table:0,legacy:true),"legacy nlist loader helper is recognized in its real namespace")
check(TCBindingLookup.loaderProvided(name:"dyld_stub_binder",library:"/usr/lib/libSystem.B.dylib",table:2,legacy:true),"legacy binding loader helper is recognized")
for (name,library,table,legacy) in [
    ("_dyld_stub_binder","/usr/lib/libSystem.B.dylib",0,true),
    ("dyld_stub_binder","@rpath/Other.dylib",0,true),
    ("dyld_stub_binder","/usr/lib/libSystem.B.dylib",1,true),
    ("dyld_stub_binder","/usr/lib/libSystem.B.dylib",0,false),
    ("other_symbol","/usr/lib/libSystem.B.dylib",0,true)
] {
    check(!TCBindingLookup.loaderProvided(name:name,library:library,table:table,legacy:legacy),"loader recognition does not excuse ordinary, wrong-provider or unsupported imports")
}
func stroke(_ strength:Double,_ time:Double,_ point:CGPoint=CGPoint(x:40,y:-20)) -> TCPadEvent {
    var output:[TCPadEvent]=[]
    let input=TCTouchpadLogic { output.append($0) };input.acceleration=strength
    input.update([.zero],time:0);input.update([point],time:time)
    precondition(output.count==1);return output[0]
}
check(stroke(0,0.01) == .move(40,-20),"acceleration off preserves exact existing deltas")
if case let .move(sx,sy)=stroke(1,0.1),case let .move(fx,fy)=stroke(1,0.01) {
    check(fx>sx && sx>=40 && fx<=120,"fast stroke gains more than slow and gain is bounded")
    check(fy == -fx/2 && sy == -sx/2,"acceleration preserves motion direction and axis ratio")
} else { preconditionFailure("relative movement expected") }
check(stroke(1,0.000001) == stroke(1,0.001),"sub-frame timestamps cannot amplify gain without bound")
for time in [0.0,-0.1,Double.nan,Double.infinity,1.0] {
    check(stroke(1,time) == .move(40,-20),"invalid, reversed and paused timestamps use unaccelerated movement")
}
check(stroke(.nan,0.01) == .move(40,-20),"invalid acceleration cannot create nonfinite output")
var accelerated:[TCPadEvent]=[]
let acceleratedPad=TCTouchpadLogic { accelerated.append($0) };acceleratedPad.acceleration=1
acceleratedPad.update([.zero,CGPoint(x:10,y:0)],time:0)
acceleratedPad.update([CGPoint(x:40,y:0),CGPoint(x:50,y:0)],time:0.01)
check(accelerated == [.scroll(40,0)],"two-finger scroll stays unaccelerated")
acceleratedPad.cancel();accelerated=[]
acceleratedPad.update([CGPoint(x:1000,y:1000)],time:1)
acceleratedPad.update([CGPoint(x:1001,y:1000)],time:1.1)
acceleratedPad.update([],time:1.2)
check(accelerated == [.move(1,0),.button(0,true),.button(0,false)],"cancel rebases timing and precision taps use raw finger travel")
var accelerationDocument=TCLayoutDocument(items:[])
let legacyAcceleration=try JSONDecoder().decode(TCLayoutDocument.self,from:JSONEncoder().encode(accelerationDocument))
check(legacyAcceleration.acceleration == nil,"old v1 layout decodes without acceleration and without migration")
for invalid in [-0.01,1.01,Double.nan,Double.infinity] {
    accelerationDocument.acceleration=invalid
    do { try TCLayoutStore.validate(accelerationDocument);preconditionFailure("invalid acceleration accepted") }
    catch { check(true,"invalid acceleration is refused before saved file replacement") }
}
accelerationDocument.acceleration=0.7
let savedAcceleration=try JSONDecoder().decode(TCLayoutDocument.self,from:JSONEncoder().encode(accelerationDocument))
check(savedAcceleration.acceleration == 0.7,"acceleration round trips independently of saved layout profiles")
let primary=TCBuiltInLayouts.items(TCBuiltInLayouts.primary)!
let originalPreset=TCBuiltInLayouts.items(TCBuiltInLayouts.legacy)!
check(primary.count == 11 && originalPreset.count == 12,"new landscape preset and original are both retained")
check(primary.filter { $0.action == .mouseLeft }.count == 2 && primary.filter { $0.action == .mouseRight }.count == 2,"landscape preset has mouse buttons on both sides")
check(primary.contains { $0.action == .key(0x11) && $0.x < 0.1 } && primary.contains { $0.action == .keyStick(.wasd) && $0.y > 0.85 },"user's Ctrl and lower WASD positions")
try TCLayoutStore.validate(TCLayoutDocument(items:primary,activeID:TCBuiltInLayouts.primary))
try TCLayoutStore.validate(TCLayoutDocument(items:originalPreset,activeID:TCBuiltInLayouts.legacy))
check(TCBuiltInLayouts.items("unknown") == nil,"unknown built-in is not silently substituted")
var sharedEvents:[String]=[]
let simultaneousPad=TCTouchpadLogic { event in sharedEvents.append("pad") }
let simultaneousKey=BCDTouchPress(action:.mouseLeft,diameter:64,send:{ event in
    switch event { case .mouse(let flags):sharedEvents.append(flags == BCDTouchEvent.leftDown ? "down":"up");default:break }
})
simultaneousPad.update([.zero],time:10)
simultaneousPad.update([CGPoint(x:40,y:0)],time:10.1)
simultaneousKey.begin()
check(sharedEvents.last == "down" && simultaneousPad.count == 1,"mouse down delivered while trackpad finger remains down")
simultaneousKey.lift()
check(sharedEvents.last == "up" && simultaneousPad.count == 1,"mouse up delivered without lifting trackpad finger")
simultaneousPad.cancel()
do {
    var history:[TCPadEvent]=[]
    let trackpad=TCTouchpadLogic { history.append($0) }
    trackpad.update([.zero],time:0);trackpad.longPress(time:0.36)
    trackpad.externalMouseButtons(held:true)
    check(history == [.button(0,true),.button(0,false)] && trackpad.count == 1 && !trackpad.dragging,"virtual mouse takes over a trackpad hold before its own edge")
    history=[];trackpad.update([CGPoint(x:30,y:0)],time:0.5)
    trackpad.externalMouseButtons(held:false);trackpad.longPress(time:1)
    trackpad.update([],time:1.1)
    check(history == [.move(30,0)],"takeover preserves movement and cannot generate a delayed tap/hold on lift")
    history=[];trackpad.externalMouseButtons(held:true);trackpad.update([.zero],time:2)
    trackpad.longPress(time:2.4);trackpad.externalMouseButtons(held:false);trackpad.longPress(time:3)
    trackpad.update([],time:3.1)
    check(history.isEmpty,"virtual hold before touch also suppresses automatic drag until that stroke ends")
    trackpad.update([.zero],time:4);trackpad.update([],time:4.1)
    check(history == [.button(0,true),.button(0,false)],"ordinary tapping returns on the next independent stroke")
}
print("Controls: \(checks) gesture, press, layout, coordinated sync, ARM64 input/path bounds and preservation checks PASS")
