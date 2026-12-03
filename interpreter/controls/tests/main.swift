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
check(roundtrip.fullScreenTrackpad == nil, "legacy document retains optional default")
var fullScreenDoc = doc; fullScreenDoc.fullScreenTrackpad = true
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
print("Controls: \(checks) gesture, press, layout and preservation checks PASS")
