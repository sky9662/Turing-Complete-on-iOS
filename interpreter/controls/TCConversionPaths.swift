// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662. Public compatibility path rules, no game bytes.
import Foundation

enum TCConversionPaths {
    enum Invalid: Error { case format }
    static let images = ["Turing Complete", "compile.dylib", "game_engine.dylib", "libsteam_api.dylib"]
    static let events = "@executable_path/Frameworks/TCEvents.framework/TCEvents"
    static func destination(_ path: String) -> String {
        for prefix in ["@rpath/", "@loader_path/"] where path.hasPrefix(prefix) {
            let name = String(path.dropFirst(prefix.count))
            if images.dropFirst().contains(name) { return "@executable_path/Frameworks/"+name }
        }
        let prefix = "/System/Library/Frameworks/"
        guard path.hasPrefix(prefix) else { return path }
        let parts = String(path.dropFirst(prefix.count)).split(separator:"/",omittingEmptySubsequences:false).map(String.init)
        let framework: String, executable: String
        if parts.count == 2 { framework = parts[0]; executable = parts[1] }
        else if parts.count == 4, parts[1] == "Versions", !parts[2].isEmpty {
            framework = parts[0]; executable = parts[3]
        } else { return path }
        guard framework == executable+".framework" else { return path }
        if ["AppKit","Cocoa","OpenGL"].contains(executable) {
            return "@executable_path/Frameworks/\(executable)Shim.framework/\(executable)Shim"
        }
        // The pinned iOS SDK's IOKit install name remains versioned. Unlike
        // Foundation, removing Versions/A would name an absent SDK library.
        if executable == "IOKit", parts.count == 2 || parts[2] == "A" {
            return prefix+"IOKit.framework/Versions/A/IOKit"
        }
        return prefix+framework+"/"+executable
    }
    static func mappings(_ data: Data) throws -> [(String,String)] {
        func word(_ p: Int) throws -> Int {
            guard p >= 0, p <= data.count, data.count-p >= 4 else { throw Invalid.format }
            return (0..<4).reduce(0) { $0 | Int(data[p+$1]) << (8*$1) }
        }
        guard data.count >= 32, try word(0) == 0xfeedfacf, try word(4) == 0x0100000c,
              try word(8) == 0 else { throw Invalid.format }
        let count = try word(16), length = try word(20)
        guard count <= 2048, length <= data.count-32 else { throw Invalid.format }
        var p = 32, result: [String:String] = [:]
        let loads: Set<Int> = [0xc,0x80000018,0x8000001f,0x20,0x80000023]
        for _ in 0..<count {
            guard p <= 32+length, 32+length-p >= 8 else { throw Invalid.format }
            let kind = try word(p), size = try word(p+4)
            guard size >= 8, size % 8 == 0, size <= 32+length-p else { throw Invalid.format }
            if loads.contains(kind) {
                guard size >= 24 else { throw Invalid.format }
                let start = try word(p+8)
                guard start >= 24, start < size,
                      let end = data[(p+start)..<(p+size)].firstIndex(of:0),
                      let path = String(data:data[(p+start)..<end],encoding:.utf8),
                      !path.isEmpty, path.utf8.count <= 4096 else { throw Invalid.format }
                result[path] = destination(path)
            }
            p += size
        }
        guard p == 32+length else { throw Invalid.format }
        return result.keys.sorted().map { ($0,result[$0]!) }
    }
}
