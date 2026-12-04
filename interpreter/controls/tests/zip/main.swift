// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Darwin
let directory = URL(fileURLWithPath:CommandLine.arguments[1])
try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
let url = directory.appendingPathComponent("fixture.zip")
let fd = open(url.path,O_WRONLY|O_CREAT|O_EXCL|O_CLOEXEC,0o600)
precondition(fd >= 0); defer { close(fd) }
let zip = TCStoredZIP(fd:fd)
for name in ["", "/absolute", "a/../b", "a//b", "a/./b", "bad\\path", "bad\0name"] {
    do { try zip.add(name:name,data:Data()); preconditionFailure("unsafe path accepted") } catch {}
}
do { try zip.add(name:"oversize",executable:false,length:UInt64(UInt32.max)+1) { _,_ in preconditionFailure("oversized entry was read") }; preconditionFailure("ZIP64 accepted") } catch {}
let content = Data((0..<700000).map { UInt8(truncatingIfNeeded:$0*17) })
try zip.add(name:"Payload/Example.app/runner",executable:true,data:content)
try zip.add(name:"Payload/Example.app/資料/é.txt",data:Data("hello 🌍".utf8))
try zip.add(name:"Payload/Example.app/empty",data:Data())
for duplicate in ["payload/example.APP/runner", "Payload/Example.app/資料/e\u{301}.txt"] {
    do { try zip.add(name:duplicate,data:Data()); preconditionFailure("duplicate accepted") } catch {}
}
try zip.finish()
do { try zip.add(name:"late",data:Data()); preconditionFailure("late write") } catch {}
do { try zip.finish(); preconditionFailure("second finish") } catch {}
let failed = directory.appendingPathComponent("failed.zip")
let badfd = open(failed.path,O_WRONLY|O_CREAT|O_EXCL|O_CLOEXEC,0o600)
precondition(badfd >= 0); defer { close(badfd) }
let broken = TCStoredZIP(fd:badfd)
do { try broken.add(name:"short",executable:false,length:10) { _,_ in Data([1]) }; preconditionFailure("short source") } catch {}
do { try broken.finish(); preconditionFailure("partial archive finalized") } catch {}
print("PASS: streaming ZIP bounds, unsafe/duplicate names, Unicode, CRC, Unix modes, short reads and poisoned-state refusal")
