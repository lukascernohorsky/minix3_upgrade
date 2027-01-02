#include "native_efi_identity.h"
#include <string.h>

/* UEFI device-path wire bytes, not host ABI structs (unaligned fields). */
#define PATH_MAX_BYTES 4096
#define PATH_MAX_NODES 64
#define NODE_HEADER 4
#define SATA_TYPE 3
#define SATA_SUBTYPE 18
#define SATA_BYTES 10
#define HD_TYPE 4
#define HD_SUBTYPE 1
#define HD_BYTES 42
#define END_TYPE 0x7f
#define END_ENTIRE 0xff

static uint32_t le32(const uint8_t *p)
{
    return (uint32_t)p[0] | (uint32_t)p[1]<<8 |
        (uint32_t)p[2]<<16 | (uint32_t)p[3]<<24;
}
static uint64_t le64(const uint8_t *p)
{
    return le32(p) | (uint64_t)le32(p+4)<<32;
}

int amd64_efi_sata_identity(const uint8_t *path, size_t bytes,
    char *out, size_t capacity)
{
    static const char hex[]="0123456789abcdef";
    static const char ahci[]="ahci=yes\0";
    const uint8_t *hd=NULL;
    unsigned sata=0, nodes=0;
    int ended=0;
    if (!path || !out || bytes<NODE_HEADER || bytes>PATH_MAX_BYTES) return -1;

    while (bytes>=NODE_HEADER && nodes++<PATH_MAX_NODES) {
        size_t length=(size_t)path[2] | (size_t)path[3]<<8;
        if (length<NODE_HEADER || length>bytes) return -1;
        if (path[0]==END_TYPE) {
            /* No multiple path instances or trailing data. */
            if (path[1]!=END_ENTIRE || length!=NODE_HEADER || bytes!=length)
                return -1;
            ended=1;
            break;
        }
        if (path[0]==SATA_TYPE && path[1]==SATA_SUBTYPE) {
            if (length!=SATA_BYTES || sata || hd) return -1;
            sata=1;
        } else if (path[0]==HD_TYPE && path[1]==HD_SUBTYPE) {
            if (length!=HD_BYTES || hd || !sata) return -1;
            hd=path;
        }
        path+=length;
        bytes-=length;
    }
    if (!ended || !sata || !hd || !le64(hd+8) || !le64(hd+16) ||
        le64(hd+16)>UINT64_MAX-le64(hd+8)) return -1;

    const char *prefix;
    size_t n;
    /* Setup's fixed profiles: MBR ESP is partition 2, GPT ESP is 1.
     * Do not interpret the SATA port as a MINIX disk minor. */
    if (hd[40]==1 && hd[41]==1 && le32(hd+4)==2) {
        prefix="rootmbr=";n=4;
    } else if (hd[40]==2 && hd[41]==2 && le32(hd+4)==1) {
        prefix="rootesp=";n=16;
    } else return -1;
    unsigned nonzero=0;
    for (size_t i=0;i<n;++i) nonzero|=hd[24+i];
    if (!nonzero) return -1;

    const size_t prefix_bytes=8, total=prefix_bytes+2*n+1+sizeof(ahci);
    if (capacity<total) return -1;
    memcpy(out,prefix,prefix_bytes);
    for (size_t i=0;i<n;++i) {
        out[prefix_bytes+2*i]=hex[hd[24+i]>>4];
        out[prefix_bytes+2*i+1]=hex[hd[24+i]&15];
    }
    out[prefix_bytes+2*n]=0;
    memcpy(out+prefix_bytes+2*n+1,ahci,sizeof(ahci));
    return (int)total;
}
