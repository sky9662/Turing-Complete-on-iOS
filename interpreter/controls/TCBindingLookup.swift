// SPDX-License-Identifier: GPL-3.0-only
import Foundation

enum TCBindingLookup {
    // This legacy linker-generated name has no C underscore prefix. Darwin's
    // dlsym adds that prefix, so it is not an ordinary C-function lookup.
    // The OS loader supplies it for lazy binding; no replacement is emitted or
    // called. The caller must also have opened the real fixed libSystem image.
    static func loaderProvided(name:String,library:String,table:Int,legacy:Bool) -> Bool {
        legacy && (table==0 || table==2) && library=="/usr/lib/libSystem.B.dylib" && name=="dyld_stub_binder"
    }
}
