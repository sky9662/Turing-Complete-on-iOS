// SPDX-License-Identifier: GPL-3.0-only
// Independent sync histories. No account, network or device writes.
import Foundation
var checks=0
func check(_ test: @autoclosure () throws -> Bool,_ why:String) {
    do { let value=try test();precondition(value,why);checks += 1 }
    catch { preconditionFailure(why+": "+String(describing:error)) }
}
typealias P = TCCloudCheckpoint.Pair
let h=String(repeating:"a",count:64),j=String(repeating:"b",count:64),k=String(repeating:"c",count:64)
let base=TCCloudCheckpoint(account:"fixture",root:"mac/",files:["levels.txt":P(local:h,remote:h)])
func decide(_ files:[String:P],_ equal:Set<String>=[]) -> TCCloudCheckpoint.Decision {
    TCCloudCheckpoint.decision(base:base,account:"fixture",root:"mac/",current:files,equivalent:equal)
}
check(decide(["levels.txt":P(local:h,remote:h)]) == .equal,"unchanged receipt needs no prompt")
check(decide(["levels.txt":P(local:j,remote:h)]) == .upload,"only this device played: upload")
check(decide(["levels.txt":P(local:h,remote:j)]) == .download,"only another device played: pull before game")
check(decide(["levels.txt":P(local:j,remote:k)]) == .review,"both played differently: ask")
check(decide(["levels.txt":P(local:j,remote:j)],["levels.txt"]) == .equal,"both reached identical data: no conflict")
check(decide(["levels.txt":P(local:nil,remote:h)]) == .review,"do not automatically propagate a local deletion")
check(decide(["levels.txt":P(local:h,remote:nil)]) == .review,"do not revive a remote deletion silently")
check(decide([:]) == .review,"both deleted: do not silently forget previous saves")
check(base.decision(account:"other",root:"mac/",current:base.files,equivalent:[]) == .review,"account isolation")
check(base.decision(account:"fixture",root:"windows/",current:base.files,equivalent:[]) == .review,"root isolation")
check(TCCloudCheckpoint.decision(base:nil,account:"fixture",root:"mac/",current:["levels.txt":P(remote:h)],equivalent:[]) == .download,"new empty device safely receives cloud")
check(TCCloudCheckpoint.decision(base:nil,account:"fixture",root:"mac/",current:["levels.txt":P(local:h,remote:j)],equivalent:[]) == .review,"first existing unequal copies need an explicit choice")
check(TCCloudCheckpoint.decision(base:nil,account:"fixture",root:"mac/",current:["levels.txt":P(local:h,remote:h)],equivalent:["levels.txt"]) == .equal,"first equal copies establish baseline")
let acknowledged=TCCloudCheckpoint(account:"fixture",root:"mac/",files:["levels.txt":P(local:h,remote:h),"schematics/kept/circuit.data":P(remote:k)])
check(acknowledged.decision(account:"fixture",root:"mac/",current:acknowledged.files,equivalent:["levels.txt"]) == .equal,"an explicitly kept cloud-only file does not prompt every launch")
var next=acknowledged.files;next["levels.txt"]=P(local:j,remote:h)
check(acknowledged.decision(account:"fixture",root:"mac/",current:next,equivalent:[]) == .upload,"cloud-only files remain untouched when local progress advances")
next["schematics/kept/circuit.data"]=P(remote:j)
check(acknowledged.decision(account:"fixture",root:"mac/",current:next,equivalent:[]) == .review,"another device updated a kept file during play: preserve for review")
let a=Data("\"z\",true,\"Default\",\r\n\"a\",false,\"Default\",\r\n".utf8)
let b=Data("\"a\",false,\"Default\",\n\"z\",true,\"Default\",\n".utf8)
check(TCProgressRows.canonical(a)==TCProgressRows.canonical(b),"row order and CRLF do not create local changes")
let unknown=Data("unknown-format\r\n".utf8)
check(TCProgressRows.canonical(unknown)==unknown,"unknown formats keep exact bytes")
let dir=FileManager.default.temporaryDirectory.appendingPathComponent("tc-checkpoint-"+UUID().uuidString)
try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
defer { try? FileManager.default.removeItem(at:dir) }
let url=dir.appendingPathComponent("receipt.json")
check(try TCCloudCheckpoint.read(url)==nil,"missing receipt is not invented")
try base.write(url)
check(try TCCloudCheckpoint.read(url)==base,"verified receipt survives restart")
try acknowledged.write(url)
check(try TCCloudCheckpoint.read(url.appendingPathExtension("backup"))==base,"previous receipt is retained")
var invalid=base;invalid.version=2
do { try invalid.write(url);preconditionFailure("future receipt accepted") } catch { checks += 1 }
check(try TCCloudCheckpoint.read(url)==acknowledged,"failed receipt update preserves valid baseline")
invalid=base;invalid.files=["levels.txt":P(local:"not-a-hash")]
do { try invalid.write(url);preconditionFailure("invalid hash accepted") } catch { checks += 1 }
for n in 0..<64 {
    let suffix="schematics/f\(n)/circuit.data"
    let local=["levels.txt":P(local:h,remote:h),suffix:P(local:j)]
    check(decide(local,["levels.txt"]) == .upload,"new local circuits can upload without replacing remote progress")
    let remote=["levels.txt":P(local:h,remote:h),suffix:P(remote:j)]
    check(decide(remote,["levels.txt"]) == .download,"new cloud circuits download at startup")
}
print("Cloud checkpoint: \(checks) three-way history, account/root, deletion, semantic progress and recovery checks PASS")
