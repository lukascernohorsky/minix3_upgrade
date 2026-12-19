#include <sys/types.h>
#include <stdint.h>
#include <inttypes.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "gpt.h"

#define SECTOR 512
#define MAX_TABLE (1024U * 1024)
static const uint8_t esp_type[16] = {
    0x28,0x73,0x2a,0xc1,0x1f,0xf8,0xd2,0x11,0xba,0x4b,0,0xa0,0xc9,0x3e,0xc9,0x3b
};

struct gpt {
    uint64_t first, last, table;
    uint32_t count, stride, crc;
    uint8_t guid[16], *entries;
};

static uint32_t le32(const uint8_t *p)
{
    return p[0] | (uint32_t)p[1]<<8 | (uint32_t)p[2]<<16 | (uint32_t)p[3]<<24;
}
static uint64_t le64(const uint8_t *p)
{
    return le32(p) | (uint64_t)le32(p+4)<<32;
}
static uint32_t crc32(const uint8_t *p, size_t n)
{
    uint32_t v = UINT32_MAX;
    unsigned i;
    while (n--) {
        v ^= *p++;
        for (i=0;i<8;i++) v = (v>>1) ^ ((0U-(v&1)) & UINT32_C(0xedb88320));
    }
    return ~v;
}
static int nonzero(const uint8_t *p, size_t n)
{
    while (n--) if (*p++) return 1;
    return 0;
}
static int read_at(int fd, uint64_t lba, void *data, size_t bytes)
{
    uint8_t *p = data;
    uint64_t offset;
    off_t pos;
    ssize_t n;
    if (lba > (INT64_MAX - MAX_TABLE) / SECTOR) return 0;
    offset = lba * SECTOR;
    pos = (off_t)offset;
    if (pos < 0 || (uint64_t)pos != offset) return 0;
    while (bytes) {
        n = pread(fd, p, bytes, pos);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) return 0;
        p += n; pos += n; bytes -= n;
    }
    return 1;
}

static int load_gpt(int fd, uint64_t sectors, int backup, struct gpt *g)
{
    uint8_t h[SECTOR];
    uint64_t here=backup?sectors-1:1, other=backup?1:sectors-1, blocks;
    uint32_t length, check;
    size_t bytes;
    if (!read_at(fd,here,h,sizeof(h)) || memcmp(h,"EFI PART",8) ||
        le32(h+8)!=0x00010000 || le64(h+24)!=here || le64(h+32)!=other)
        return 0;
    length=le32(h+12); check=le32(h+16);
    if (length<92 || length>SECTOR || le32(h+20)!=0) return 0;
    memset(h+16,0,4);
    if (crc32(h,length)!=check) return 0;
    g->first=le64(h+40); g->last=le64(h+48);
    memcpy(g->guid,h+56,16);
    g->table=le64(h+72); g->count=le32(h+80);
    g->stride=le32(h+84); g->crc=le32(h+88);
    if (g->first<2 || g->first>g->last || g->last>=sectors-1 ||
        !nonzero(g->guid,16) || !g->count || g->count>4096 ||
        g->stride<128 || g->stride%128 || g->stride>MAX_TABLE/g->count)
        return 0;
    bytes=(size_t)g->count*g->stride;
    blocks=(bytes+SECTOR-1)/SECTOR;
    if ((!backup && (g->table<2 || g->table>g->first || blocks>g->first-g->table)) ||
        (backup && (g->table<=g->last || g->table>=here || blocks>here-g->table)))
        return 0;
    /* Block devices may require aligned transfer lengths. CRC only the
     * defined entry bytes, not sector padding. */
    g->entries=malloc((size_t)blocks*SECTOR);
    return g->entries && read_at(fd,g->table,g->entries,(size_t)blocks*SECTOR) &&
        crc32(g->entries,bytes)==g->crc;
}

static int find_esp(const struct gpt *g, const uint8_t *id,
    uint64_t *first, uint64_t *count)
{
    uint32_t i,j;
    int found=0;
    for (i=0;i<g->count;i++) {
        const uint8_t *p=g->entries+(size_t)i*g->stride;
        uint64_t a,b;
        if (!nonzero(p,16)) continue;
        a=le64(p+32); b=le64(p+40);
        if (a<g->first || b>g->last || a>b || !nonzero(p+16,16)) return 0;
        for (j=0;j<i;j++) {
            const uint8_t *q=g->entries+(size_t)j*g->stride;
            if (!nonzero(q,16)) continue;
            if (!memcmp(p+16,q+16,16) || (a<=le64(q+40) && b>=le64(q+32))) return 0;
        }
        if (!memcmp(p+16,id,16)) {
            if (memcmp(p,esp_type,16) || found) return 0;
            *first=a; *count=b-a+1; found=1;
        }
    }
    return found;
}

int gpt_probe(const char *path, const char *size, const char *id)
{
    uint8_t mbr[SECTOR], guid[16];
    struct gpt a={0}, b={0};
    uint64_t sectors, first=0, count=0;
    char *end;
    int fd=-1, result=1;
    unsigned i;
    if (!size[0] || strspn(size,"0123456789")!=strlen(size) ||
        strlen(id)!=32 || strspn(id,"0123456789abcdef")!=32) goto out;
    errno=0; sectors=strtoull(size,&end,10);
    if (errno || *end || sectors<34 || sectors>(INT64_MAX-MAX_TABLE)/SECTOR)
        goto out;
    for (i=0;i<16;i++) {
        char hex[3]={id[2*i],id[2*i+1],0};
        guid[i]=(uint8_t)strtoul(hex,NULL,16);
    }
    if (!nonzero(guid,16)) goto out;
    fd=open(path,O_RDONLY);
    if (fd<0 || !read_at(fd,0,mbr,sizeof(mbr)) || mbr[510]!=0x55 ||
        mbr[511]!=0xaa || mbr[450]!=0xee || le32(mbr+454)!=1 ||
        le32(mbr+458)!=(sectors-1>UINT32_MAX?UINT32_MAX:sectors-1) ||
        nonzero(mbr+462,48)) goto out;
    if (!load_gpt(fd,sectors,0,&a) || !load_gpt(fd,sectors,1,&b) ||
        a.first!=b.first || a.last!=b.last || memcmp(a.guid,b.guid,16) ||
        a.count!=b.count || a.stride!=b.stride || a.crc!=b.crc ||
        memcmp(a.entries,b.entries,(size_t)a.count*a.stride) ||
        !find_esp(&a,guid,&first,&count)) goto out;
    printf("%" PRIu64 " %" PRIu64 "\n",first,count);
    result=0;
out:
    if (fd>=0) close(fd);
    free(a.entries); free(b.entries);
    if (result) fprintf(stderr,"GPT audit refused invalid, inconsistent or unmatched ESP identity\n");
    return result;
}
