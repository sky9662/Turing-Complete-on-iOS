// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662. Bounded ordinary ARM64 slice selection.
import Foundation

enum TCMachOInput {
    enum Invalid: Error { case format }
    static func arm64(_ data: Data) throws -> Data {
        func number(_ offset: Int, _ size: Int, big: Bool = false) throws -> UInt64 {
            guard offset >= 0, offset <= data.count, size <= data.count - offset else { throw Invalid.format }
            var value: UInt64 = 0
            for i in 0..<size {
                let shift = (big ? size - i - 1 : i) * 8
                value |= UInt64(data[data.startIndex + offset + i]) << shift
            }
            return value
        }
        let image: Data
        if data.starts(with: [0xcf,0xfa,0xed,0xfe]) { image = data }
        else {
            let wide = data.starts(with: [0xca,0xfe,0xba,0xbf])
            guard wide || data.starts(with: [0xca,0xfe,0xba,0xbe]) else { throw Invalid.format }
            let count = try number(4,4,big:true), stride = wide ? 32 : 20
            guard count > 0, count <= 64, 8 + Int(count)*stride <= data.count else { throw Invalid.format }
            var slices: [Range<Int>] = []
            for i in 0..<Int(count) {
                let p = 8+i*stride
                guard try number(p,4,big:true) == 0x0100000c,
                      try number(p+4,4,big:true) & 0xff == 0 else { continue }
                let offset = try number(p+8,wide ? 8 : 4,big:true)
                let size = try number(p+(wide ? 16 : 12),wide ? 8 : 4,big:true)
                guard offset >= UInt64(8+Int(count)*stride), offset <= UInt64(data.count),
                      size >= 32, size <= UInt64(data.count)-offset, size <= 64*1024*1024 else { throw Invalid.format }
                slices.append(Int(offset)..<Int(offset+size))
            }
            guard slices.count == 1 else { throw Invalid.format }
            image = Data(data[slices[0]])
        }
        guard image.count >= 32, image.count <= 64*1024*1024,
              image.starts(with: [0xcf,0xfa,0xed,0xfe]),
              image[4..<8] == Data([0x0c,0,0,1]), image[8] == 0 else { throw Invalid.format }
        return image
    }
}

