// SPDX-License-Identifier: GPL-3.0-only
// Read-only inspection of this signed executable's main-function stack range.
// Never start UIKit from +load or an image initializer reached through dlopen.
#import <Foundation/Foundation.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <execinfo.h>
#include <dlfcn.h>
#include <stdint.h>
#include <string.h>
static uintptr_t mainLow,mainHigh;
static void TCFindMainRange(void) {
    const struct mach_header_64 *header=(const void *)_dyld_get_image_header(0);
    if(!header||header->magic!=MH_MAGIC_64||header->filetype!=MH_EXECUTE||header->ncmds>2048||header->sizeofcmds>1024*1024)return;
    const uint8_t *cursor=(const void *)(header+1),*end=cursor+header->sizeofcmds;
    const struct segment_command_64 *text=NULL,*link=NULL;
    const struct linkedit_data_command *functions=NULL;
    uint64_t entry=0,codeStart=0,codeEnd=0;
    for(uint32_t i=0;i<header->ncmds;i++) {
        if((uint64_t)(end-cursor)<8)return;
        const struct load_command *command=(const void *)cursor;
        if(command->cmdsize<8||command->cmdsize%8||command->cmdsize>(uint64_t)(end-cursor))return;
        if(command->cmd==LC_MAIN) {
            if(command->cmdsize!=sizeof(struct entry_point_command))return;
            entry=((const struct entry_point_command *)command)->entryoff;
        }
        if(command->cmd==LC_FUNCTION_STARTS) {
            if(command->cmdsize!=sizeof(struct linkedit_data_command))return;
            functions=(const void *)command;
        }
        if(command->cmd==LC_SEGMENT_64) {
            if(command->cmdsize<sizeof(struct segment_command_64))return;
            const struct segment_command_64 *segment=(const void *)command;
            if(segment->nsects>(command->cmdsize-sizeof(*segment))/sizeof(struct section_64))return;
            if(!strncmp(segment->segname,"__TEXT",16)) {
                text=segment;const struct section_64 *sections=(const void *)(segment+1);
                for(uint32_t j=0;j<segment->nsects;j++)if(!strncmp(sections[j].sectname,"__text",16)) {
                    if(sections[j].addr<segment->vmaddr)return;
                    codeStart=sections[j].addr-segment->vmaddr;
                    if(codeStart>segment->vmsize||sections[j].size>segment->vmsize-codeStart)return;
                    codeEnd=codeStart+sections[j].size;
                }
            }
            if(!strncmp(segment->segname,"__LINKEDIT",16))link=segment;
        }
        cursor+=command->cmdsize;
    }
    if(cursor!=end||!text||text->fileoff||!link||!functions||entry<codeStart||entry>=codeEnd||link->vmaddr<text->vmaddr)return;
    const uint64_t offset=functions->dataoff,size=functions->datasize;
    if(!size||size>1024*1024||offset<link->fileoff||offset-link->fileoff>link->filesize||size>link->filesize-(offset-link->fileoff))return;
    const uintptr_t base=(uintptr_t)header;
    const uint64_t fileDelta=offset-link->fileoff,vmDelta=link->vmaddr-text->vmaddr;
    if(fileDelta>link->vmsize||size>link->vmsize-fileDelta||fileDelta>UINT64_MAX-vmDelta)return;
    const uint64_t relative=vmDelta+fileDelta;
    if(relative>UINTPTR_MAX-base||size>UINTPTR_MAX-base-relative||codeEnd>UINTPTR_MAX-base)return;
    const uint8_t *bytes=(const void *)(base+relative);uint64_t position=0,function=0,next=codeEnd;BOOL found=NO;
    while(position<size) {
        uint64_t delta=0;BOOL complete=NO;
        for(unsigned shift=0;shift<70;shift+=7) {
            if(position>=size)return;uint8_t value=bytes[position++];
            if(shift==63&&(value&127)>1)return;
            delta|=(uint64_t)(value&127)<<shift;
            if(!(value&128)){complete=YES;break;}
        }
        if(!complete)return;if(!delta)break;
        if(delta>UINT64_MAX-function)return;function+=delta;
        if(function==entry)found=YES;
        else if(found&&function>entry){next=MIN(function,codeEnd);break;}
    }
    if(found&&next>entry){mainLow=base+entry;mainHigh=base+next;}
}
static void TCMainRangeOnce(void) { static dispatch_once_t once;dispatch_once(&once,^{TCFindMainRange();}); }
BOOL TCGameMainRangeKnown(void) { TCMainRangeOnce();return mainLow&&mainHigh>mainLow; }
BOOL TCGameMainOnStack(void) {
    if(!TCGameMainRangeKnown())return NO;
    void *frames[128];int count=backtrace(frames,128);
    for(int i=1;i<count;i++) {
        uintptr_t pc=(uintptr_t)frames[i];
        if(pc>mainLow&&pc<=mainHigh)return YES; // Return PC belongs to the call just before it.
        Dl_info info={0};
        if(dladdr(frames[i],&info)&&info.dli_fname) {
            if(strstr(info.dli_fname,"dyld"))return NO;
            if(strstr(info.dli_fname,"libobjc")&&info.dli_sname&&
               (strstr(info.dli_sname,"load_methods")||strstr(info.dli_sname,"initialize")))return NO;
        }
    }
    return NO;
}
