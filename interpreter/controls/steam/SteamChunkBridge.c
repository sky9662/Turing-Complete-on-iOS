// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright 2026 sky9662.
// Madeira Converter Exception: see LICENSE-EXCEPTION.md.
// LZMA ABI/alone wrapper adapted from BCD lzma_shim.c, copyright 2026
// Jfishin, 125hz, revision 8c784fe01359ece82158567676948628f5f41099.
// Modified 2026-12-04: finite input/output/decoder memory, complete-consumption
// checks, strict container bounds and CRC; no fatal-error educational decoder.
// Format reference: SteamRE/SteamKit Util/{VZipUtil,VZstdUtil}.cs.
#include "SteamChunkBridge.h"
#include <stdlib.h>
#include <string.h>
#include <limits.h>
#include <zlib.h>
#define ZSTD_STATIC_LINKING_ONLY
#define ZSTDLIB_VISIBLE
#define ZSTDERRORLIB_VISIBLE
#include "zstd.h"

#define CHUNK_LIMIT ((size_t)64 * 1024 * 1024)
#define INPUT_LIMIT (CHUNK_LIMIT + 4096)
static uint32_t rd32(const uint8_t *p) {
    return (uint32_t)p[0] | (uint32_t)p[1] << 8 |
           (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24;
}
static unsigned rd16(const uint8_t *p) { return p[0] | (unsigned)p[1] << 8; }

// Apple SDK supplies liblzma.tbd without its headers. These are the stable
// public stream ABI declarations used by the pinned upstream wrapper.
typedef struct {
    const uint8_t *next_in; size_t avail_in; uint64_t total_in;
    uint8_t *next_out; size_t avail_out; uint64_t total_out;
    const void *allocator; void *internal;
    void *reserved_ptr1, *reserved_ptr2, *reserved_ptr3, *reserved_ptr4;
    uint64_t reserved_int1, reserved_int2;
    size_t reserved_int3, reserved_int4; int reserved_enum1, reserved_enum2;
} tc_lzma_stream;
extern int lzma_alone_decoder(tc_lzma_stream *, uint64_t);
extern int lzma_code(tc_lzma_stream *, int);
extern void lzma_end(tc_lzma_stream *);

static int vzip(const uint8_t *in, size_t n, uint8_t *out, size_t cap) {
    if (n <= 22 || memcmp(in, "VZa", 3) || memcmp(in+n-2, "zv", 2) ||
        rd32(in+n-6) != cap || in[7] >= 225 || rd32(in+8) > 32*1024*1024U) return -1;
    size_t raw_size = n-22, size = raw_size+13;
    uint8_t *alone = malloc(size);
    if (!alone) return -2;
    memcpy(alone, in+7, 5);
    for (unsigned i=0; i<8; ++i) alone[5+i] = (uint8_t)((uint64_t)cap >> (8*i));
    memcpy(alone+13, in+12, raw_size);
    tc_lzma_stream stream;
    memset(&stream, 0, sizeof stream);
    int rc = lzma_alone_decoder(&stream, 64*1024*1024ULL);
    if (rc == 0) {
        stream.next_in=alone; stream.avail_in=size;
        stream.next_out=out; stream.avail_out=cap;
        rc=lzma_code(&stream, 3); // LZMA_FINISH, STREAM_END=1
        rc=(rc == 1 && stream.total_out == cap && stream.avail_in == 0) ? 0 : -3;
    }
    lzma_end(&stream);
    free(alone);
    if (rc || (uint32_t)crc32(0, out, (uInt)cap) != rd32(in+n-10)) return -3;
    return 0;
}

// Bound all Zstandard context allocations, including corrupt-input errors.
typedef union { max_align_t alignment; size_t bytes; } allocation_header;
typedef struct { size_t used; } allocation_budget;
static void *bounded_alloc(void *opaque, size_t size) {
    allocation_budget *budget=opaque;
    if (size > 32*1024*1024U-budget->used || size > SIZE_MAX-sizeof(allocation_header)) return NULL;
    allocation_header *p=malloc(sizeof(*p)+size);
    if (!p) return NULL;
    p->bytes=size; budget->used+=size;
    return p+1;
}
static void bounded_free(void *opaque, void *address) {
    if (!address) return;
    allocation_budget *budget=opaque;
    allocation_header *p=(allocation_header *)address-1;
    budget->used-=p->bytes; free(p);
}
static int vzstd(const uint8_t *in, size_t n, uint8_t *out, size_t cap) {
    if (n <= 23 || memcmp(in, "VSZa", 4) || memcmp(in+n-3, "zsv", 3) || rd32(in+n-11) != cap) return -1;
    const uint8_t *payload=in+8; size_t size=n-23;
    ZSTD_FrameHeader header;
    size_t rc=ZSTD_getFrameHeader(&header,payload,size);
    if (ZSTD_isError(rc) || rc != 0 || header.frameType != ZSTD_frame ||
        header.windowSize > CHUNK_LIMIT || header.dictID != 0 ||
        (header.frameContentSize != ZSTD_CONTENTSIZE_UNKNOWN && header.frameContentSize != cap)) return -1;
    rc=ZSTD_findFrameCompressedSize(payload,size);
    if (ZSTD_isError(rc) || rc != size) return -1;
    allocation_budget budget={0};
    ZSTD_customMem memory={bounded_alloc,bounded_free,&budget};
    ZSTD_DCtx *context=ZSTD_createDCtx_advanced(memory);
    if (!context) return -2;
    rc=ZSTD_decompressDCtx(context,out,cap,payload,size);
    ZSTD_freeDCtx(context);
    if (ZSTD_isError(rc) || rc != cap || budget.used != 0 ||
        (uint32_t)crc32(0,out,(uInt)cap) != rd32(in+n-15)) return -3;
    return 0;
}

static int zip_chunk(const uint8_t *in, size_t n, uint8_t *out, size_t cap) {
    if (n < 30) return -1;
    unsigned flags=rd16(in+6), method=rd16(in+8);
    // No encryption, zip64, patched data or unsupported header flags.
    if (flags & ~0x80eU || (method != 0 && method != 8)) return -1;
    size_t start=30+(size_t)rd16(in+26)+(size_t)rd16(in+28);
    if (start > n) return -1;
    int descriptor=(flags & 8) != 0;
    size_t available=n-start, compressed=rd32(in+18), consumed=0;
    if (!descriptor) {
        if (rd32(in+22) != cap || compressed > available) return -1;
        available=compressed;
    }
    if (method == 0) {
        if (cap > available || (!descriptor && compressed != cap)) return -1;
        memcpy(out,in+start,cap); consumed=cap;
    } else {
        z_stream stream; memset(&stream,0,sizeof stream);
        if (inflateInit2(&stream,-15) != Z_OK) return -2;
        stream.next_in=(Bytef *)(in+start); stream.avail_in=(uInt)available;
        stream.next_out=out; stream.avail_out=(uInt)cap;
        int rc=inflate(&stream,Z_FINISH);
        consumed=stream.total_in; size_t produced=stream.total_out;
        inflateEnd(&stream);
        if (rc != Z_STREAM_END || produced != cap || (!descriptor && consumed != compressed)) return -3;
    }
    uint32_t checksum=rd32(in+14);
    if (descriptor) {
        size_t offset=start+consumed;
        if (n-offset >= 4 && rd32(in+offset) == 0x08074b50U) offset+=4;
        if (n-offset < 12 || rd32(in+offset+4) != consumed || rd32(in+offset+8) != cap) return -1;
        checksum=rd32(in+offset);
    }
    return (uint32_t)crc32(0,out,(uInt)cap) == checksum ? 0 : -3;
}

int TCSteamChunkDecode(const uint8_t *in, size_t n, uint8_t *out, size_t cap) {
    if (!in || !out || n == 0 || n > INPUT_LIMIT || cap == 0 || cap > CHUNK_LIMIT) return -1;
    if (n >= 4 && !memcmp(in,"VSZ",3)) return vzstd(in,n,out,cap);
    if (n >= 2 && !memcmp(in,"VZ",2)) return vzip(in,n,out,cap);
    if (n >= 4 && !memcmp(in,"PK\3\4",4)) return zip_chunk(in,n,out,cap);
    // Uncompressed content is still required to pass the caller's exact
    // manifest SHA-1 and Adler-32. Recognized corrupt containers never fall back.
    if (n != cap) return -1;
    memcpy(out,in,n); return 0;
}
uint32_t TCSteamChunkAdler(const uint8_t *in, size_t n) {
    if (!in || n > CHUNK_LIMIT) return 0;
    return (uint32_t)adler32(0,in,(uInt)n);
}
