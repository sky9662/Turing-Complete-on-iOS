// SPDX-License-Identifier: GPL-3.0-only
// Compare recognized progress records without treating table order as a change.
// Unknown formats fall back to the ordinary byte/hash comparison.
import Foundation

enum TCProgressRows {
    private static let pattern = try! NSRegularExpression(pattern:#"^"([a-z0-9_]{1,128})",(true|false),"[^"\x00-\x1f\\]*",$"#)
    private static func records(_ data:Data) -> [String:Data]? {
        guard data.count<=1024*1024, String(data:data,encoding:.utf8) != nil else { return nil }
        var lines=data.split(separator:10,omittingEmptySubsequences:false)
        if lines.last?.isEmpty == true { lines.removeLast() }
        guard !lines.isEmpty, lines.count<=2048 else { return nil }
        var result:[String:Data]=[:]
        for var line in lines {
            if line.last==13 { line=line.dropLast() }
            guard !line.isEmpty, line.count<=4096, let text=String(data:line,encoding:.utf8) else { return nil }
            let range=NSRange(text.startIndex..<text.endIndex,in:text)
            guard let match=pattern.firstMatch(in:text,range:range),match.range==range,
                  let keyRange=Range(match.range(at:1),in:text) else { return nil }
            let key=String(text[keyRange])
            guard result.updateValue(Data(line),forKey:key)==nil else { return nil }
        }
        return result
    }
    static func equivalent(_ first:Data,_ second:Data) -> Bool {
        guard let a=records(first), let b=records(second) else { return false }
        return a==b
    }
    static func canonical(_ data:Data) -> Data {
        guard let rows=records(data) else { return data }
        var result=Data()
        for key in rows.keys.sorted() { result.append(rows[key]!);result.append(10) }
        return result
    }
}
