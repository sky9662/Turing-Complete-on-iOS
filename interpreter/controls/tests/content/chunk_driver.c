// Independently authored synthetic chunk/sanitizer driver; no game input.
#include "SteamChunkBridge.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static uint32_t word(const uint8_t *p) {
    return (uint32_t)p[0] | (uint32_t)p[1]<<8 | (uint32_t)p[2]<<16 | (uint32_t)p[3]<<24;
}
int main(void) {
    uint8_t header[8];
    while (fread(header,1,8,stdin) == 8) {
        size_t n=word(header), cap=word(header+4);
        if (n > 1024*1024 || cap > 1024*1024) return 2;
        uint8_t *in=malloc(n ? n : 1), *out=malloc(cap ? cap : 1);
        if (!in || !out || fread(in,1,n,stdin) != n) return 3;
        int32_t rc=TCSteamChunkDecode(in,n,out,cap);
        if (fwrite(&rc,1,4,stdout) != 4) return 4;
        if (rc == 0 && fwrite(out,1,cap,stdout) != cap) return 4;
        free(in); free(out);
    }
    // Structured hostile prefixes exercise real decoders, not raw fallback.
    uint32_t random=0x5eeda11;
    uint8_t in[512], out[256];
    for (unsigned i=0; i<20000; ++i) {
        for (unsigned j=0; j<sizeof in; ++j) {
            random=random*1664525U+1013904223U; in[j]=(uint8_t)(random>>24);
        }
        const char *prefix=(i%3 == 0) ? "VSZa" : (i%3 == 1) ? "VZa?" : "PK\3\4";
        memcpy(in,prefix,4);
        (void)TCSteamChunkDecode(in,4+i%509,out,1+i%256);
    }
    return 0;
}
