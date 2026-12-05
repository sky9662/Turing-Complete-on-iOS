// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662. Only the installed, already loaded signed provider.
#import <Foundation/Foundation.h>
#include <dlfcn.h>
#include <stdlib.h>
#include <string.h>
#include "imgui_modal_status.h"
__attribute__((visibility("hidden"))) void *TCOpenImGuiEngine(void) {
    @autoreleasepool {
        const char *path = NULL;
#if defined(TCI_UI_TEST) && TCI_UI_TEST
        path = getenv("TCI_IMGUI_TEST_LIBRARY");
#else
        NSURL *frameworks = NSBundle.mainBundle.privateFrameworksURL;
        path = [[frameworks URLByAppendingPathComponent:@"game_engine.dylib"] fileSystemRepresentation];
#endif
        // No fallback may load a library from Downloads or Conversions.
        return path ? dlopen(path,RTLD_LAZY|RTLD_LOCAL|RTLD_NOLOAD) : NULL;
    }
}
void TCImGuiWriteStatus(void) {
    const char *option = getenv("TCI_LOCAL_CONTROL");
    if (!option || strcmp(option,"1") || !NSThread.isMainThread) return;
    @autoreleasepool {
        TCImGuiWindowRecord records[TC_IMGUI_WINDOW_LIMIT];int32_t frame=0;uint64_t relocations=0;
        const size_t count=TCImGuiCopyWindowSnapshot(records,TC_IMGUI_WINDOW_LIMIT,&frame,&relocations);
        NSMutableArray *windows=[NSMutableArray new];
        for(size_t i=0;i<count;i++) {
            const TCImGuiWindowRecord *record=&records[i];
            NSString *name=[NSString stringWithUTF8String:record->name]?:@"(unnamed)";
            [windows addObject:@{@"name":name,@"x":@(record->x),@"y":@(record->y),
                @"width":@(record->width),@"height":@(record->height),
                @"work_x":@(record->work_x),@"work_y":@(record->work_y),
                @"work_width":@(record->work_width),@"work_height":@(record->work_height),
                @"frame":@(record->frame),@"flags":@(record->flags),@"popup":@(record->popup),
                @"relocations":@(record->relocations)}];
        }
        NSDictionary *status=@{@"schema":@1,@"frame":@(frame),@"relocations":@(relocations),@"windows":windows};
        NSData *data=[NSJSONSerialization dataWithJSONObject:status options:NSJSONWritingSortedKeys error:NULL];
        NSURL *documents=[NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
        if(data&&documents)[data writeToURL:[documents URLByAppendingPathComponent:@"TCI-imgui-windows.json"] options:NSDataWritingAtomic error:NULL];
    }
}
