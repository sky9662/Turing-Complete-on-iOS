// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662. Streaming ZIP32, stored entries, no native-code loading.
import Foundation
import Darwin

final class TCStoredZIP {
    enum Invalid: Error { case path, duplicate, limit, state, io }
    private let fd: Int32
    private var offset: UInt64 = 0, central: [Data] = []
    private var names: Set<String> = [], finished = false, poisoned = false
    private static let crcTable: [UInt32] = (0..<256).map { value in
        var c = UInt32(value)
        for _ in 0..<8 { c = c & 1 == 1 ? 0xedb88320 ^ (c >> 1) : c >> 1 }
        return c
    }
    init(fd: Int32) { self.fd = fd }
    private static func fields(_ values: [(UInt64,Int)]) -> Data {
        var data = Data()
        for (value,size) in values { for i in 0..<size { data.append(UInt8(truncatingIfNeeded:value >> (8*i))) } }
        return data
    }
    private func write(_ data: Data) throws {
        guard UInt64(data.count) <= UInt64(UInt32.max)-offset else { throw Invalid.limit }
        try data.withUnsafeBytes { (bytes:UnsafeRawBufferPointer) in
            var done = 0
            while done < data.count {
                try Task.checkCancellation()
                let n = Darwin.write(fd,bytes.baseAddress!.advanced(by:done),data.count-done)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { throw Invalid.io }; done += n
            }
        }
        offset += UInt64(data.count)
    }
    func add(name: String, executable: Bool, length: UInt64,
             read: (UInt64,Int) throws -> Data) throws {
        guard !finished, !poisoned else { throw Invalid.state }
        let components = name.split(separator:"/",omittingEmptySubsequences:false)
        guard !components.isEmpty, components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
              !name.contains("\\"), !name.contains("\0") else { throw Invalid.path }
        let key = name.precomposedStringWithCanonicalMapping.lowercased(), encoded = Data(name.utf8)
        guard !names.contains(key) else { throw Invalid.duplicate }
        guard encoded.count <= 65535, central.count < 20000, length <= UInt64(UInt32.max),
              length <= UInt64(UInt32.max)-offset else { throw Invalid.limit }
        try Task.checkCancellation(); poisoned = true
        let start = offset
        try write(Self.fields([(0x04034b50,4),(20,2),(0x808,2),(0,2),(0,2),(0x21,2),
                               (0,4),(0,4),(0,4),(UInt64(encoded.count),2),(0,2)])+encoded)
        var cursor: UInt64 = 0, crc: UInt32 = 0xffffffff
        while cursor < length {
            try Task.checkCancellation()
            let count = Int(min(UInt64(256*1024),length-cursor)), data = try read(cursor,count)
            guard data.count == count else { throw Invalid.io }
            data.withUnsafeBytes { bytes in
                for byte in bytes.bindMemory(to:UInt8.self) { crc = Self.crcTable[Int((crc ^ UInt32(byte)) & 255)] ^ (crc >> 8) }
            }
            try write(data); cursor += UInt64(count)
        }
        crc ^= 0xffffffff
        try write(Self.fields([(0x08074b50,4),(UInt64(crc),4),(length,4),(length,4)]))
        let mode: UInt64 = executable ? 0o100755 : 0o100644
        central.append(Self.fields([(0x02014b50,4),(0x314,2),(20,2),(0x808,2),(0,2),(0,2),(0x21,2),
            (UInt64(crc),4),(length,4),(length,4),(UInt64(encoded.count),2),(0,2),(0,2),(0,2),(0,2),(mode<<16,4),(start,4)])+encoded)
        names.insert(key); poisoned = false
    }
    func add(name: String, executable: Bool = false, data: Data) throws {
        try add(name:name,executable:executable,length:UInt64(data.count)) { offset,count in
            Data(data[Int(offset)..<Int(offset)+count])
        }
    }
    func finish() throws {
        guard !finished, !poisoned else { throw Invalid.state }
        try Task.checkCancellation(); poisoned = true
        let start = offset
        for entry in central { try write(entry) }
        let size = offset-start, count = UInt64(central.count)
        try write(Self.fields([(0x06054b50,4),(0,2),(0,2),(count,2),(count,2),(size,4),(start,4),(0,2)]))
        guard fsync(fd) == 0 else { throw Invalid.io }; finished = true
    }
}
