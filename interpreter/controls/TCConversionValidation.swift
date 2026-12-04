// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662. Metadata checks never load downloaded native code.
import Foundation
import Darwin

struct TCConversionMetadata: Decodable {
    struct Import: Decodable { let name, library: String; let ordinal, table: Int; let weak: Bool }
    let schema: Int
    let two_level: Bool
    let dependencies, exports: [String]
    let imports: [Import]
    static func read(_ input: Data, exportsOnly: Bool = false) throws -> Self {
        var pointer: UnsafeMutablePointer<UInt8>?, size = 0
        let rc = input.withUnsafeBytes { bytes in
            TCMachOReport(bytes.bindMemory(to:UInt8.self).baseAddress,input.count,exportsOnly ? 1 : 0,&pointer,&size)
        }
        defer { if let pointer { TCConverterFree(pointer) } }
        guard rc == 0, let pointer, size > 0, size <= 16*1024*1024 else { throw TCConversionValidation.Invalid.format }
        let value = try JSONDecoder().decode(Self.self,from:Data(bytes:pointer,count:size))
        guard value.schema == 1, value.dependencies.count <= 240, value.exports.count <= 250000,
              value.imports.count <= 250000 else { throw TCConversionValidation.Invalid.format }
        return value
    }
}

enum TCConversionValidation {
    enum Invalid: String, Error { case format, dependency, symbol }
    struct Failure: Error { let category:Invalid;let stage,subject:String }
    static let frameworks = ["AppKitShim","CocoaShim","HIToolboxShim","MesaCore","MoltenVK","OpenGLShim","TCI","TCEvents","TCControls"]
    static let systemLibraries: Set<String> = Set([
        "CoreFoundation","CoreGraphics","CoreServices","CoreVideo","Foundation","OpenAL","Security","UniformTypeIdentifiers"
    ].map { "/System/Library/Frameworks/\($0).framework/\($0)" } + [
        "/System/Library/Frameworks/IOKit.framework/Versions/A/IOKit",
        "/usr/lib/libSystem.B.dylib","/usr/lib/libc++.1.dylib","/usr/lib/libobjc.A.dylib"
    ])
    struct Result { let libraries, imports: Int }
    static func validate(_ images: [String:Data], bundle: URL) throws -> Result {
        guard Set(images.keys) == Set(TCConversionPaths.images) else { throw Invalid.format }
        var reports: [String:TCConversionMetadata] = [:], available: [String:Set<String>] = [:]
        for name in TCConversionPaths.images {
            let report:TCConversionMetadata
            do { report=try TCConversionMetadata.read(images[name]!) }
            catch { throw Failure(category:.format,stage:"converted_metadata",subject:name) }
            guard !report.imports.contains(where: { $0.name == "_pthread_jit_write_protect_np" }) else { throw Invalid.symbol }
            reports[name] = report
            if name.hasSuffix(".dylib") { available["@executable_path/Frameworks/"+name] = Set(report.exports) }
        }
        // These files belong to the installed signed app. Parse their exports
        // as data; never dlopen a file from Downloads or Conversions.
        for name in frameworks {
            let url = bundle.appendingPathComponent("Frameworks/\(name).framework/\(name)")
            let data:Data
            do {
                let info = try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
                guard info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize,
                      size > 0, size <= 128*1024*1024 else { throw Invalid.dependency }
                data=try Data(contentsOf:url,options:.mappedIfSafe)
                guard data.count == size else { throw Invalid.dependency }
            } catch { throw Failure(category:.dependency,stage:"installed_framework",subject:name) }
            do { available["@executable_path/Frameworks/\(name).framework/\(name)"] = Set(try TCConversionMetadata.read(data,exportsOnly:true).exports) }
            catch { throw Failure(category:.format,stage:"framework_metadata",subject:name) }
        }
        let dependencies = Set(reports.values.flatMap(\.dependencies))
        var handles: [String:UnsafeMutableRawPointer] = [:]
        defer { for handle in handles.values { dlclose(handle) } }
        for path in dependencies.sorted() where available[path] == nil {
            // Only this fixed set of normal, built-in OS libraries may be
            // queried. Downloaded image names are handled by metadata above.
            guard systemLibraries.contains(path), let handle = dlopen(path,RTLD_LAZY|RTLD_LOCAL) else { throw Failure(category:.dependency,stage:"system_library",subject:path) }
            handles[path] = handle
        }
        var cache: [String:Bool] = [:]
        func systemContains(_ path: String, _ name: String) -> Bool {
            guard let handle = handles[path], name.hasPrefix("_"), !name.contains("\0") else { return false }
            let key = path+"\0"+name
            if let value = cache[key] { return value }
            _ = dlerror(); _ = dlsym(handle,String(name.dropFirst()))
            let value = dlerror() == nil; cache[key] = value; return value
        }
        var visible = Set(reports.values.flatMap(\.exports))
        for names in available.values { visible.formUnion(names) }
        var checked = 0
        for name in TCConversionPaths.images {
            let report=reports[name]!
            let own = Set(report.exports)
            let legacy=report.imports.contains { $0.table==2 }
            for item in report.imports where !item.weak {
                let found: Bool
                if TCBindingLookup.loaderProvided(name:item.name,library:item.library,table:item.table,legacy:legacy) {
                    found=handles[item.library] != nil
                }
                else if !report.two_level { found = visible.contains(item.name) || handles.keys.contains { systemContains($0,item.name) } }
                else if item.table != 0 && item.ordinal == 0 { found = own.contains(item.name) }
                else if (item.table != 0 && item.ordinal == -1) || (item.table == 0 && item.ordinal == 0xff) {
                    found = reports["Turing Complete"]!.exports.contains(item.name)
                }
                else if !item.library.isEmpty {
                    found = available[item.library]?.contains(item.name) ?? systemContains(item.library,item.name)
                } else {
                    found = visible.contains(item.name) || handles.keys.contains { systemContains($0,item.name) }
                }
                guard found else { throw Failure(category:.symbol,stage:"import_lookup",subject:name+":"+item.library+":"+item.name) }; checked += 1
            }
        }
        return Result(libraries:dependencies.count,imports:checked)
    }
}
