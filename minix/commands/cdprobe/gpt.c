#include <sys/types.h>
#include <sys/stat.h>
#if defined(__minix) || defined(__minix__)
#include <sys/ioctl.h>
#include <minix/partition.h>
#endif
#include <stdint.h>
#include <inttypes.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <minix/gpt_layout.h>
#include "gpt.h"

static const uint8_t esp_type[16] = {
    0x28,0x73,0x2a,0xc1,0x1f,0xf8,0xd2,0x11,0xba,0x4b,0,0xa0,0xc9,0x3e,0xc9,0x3b
};

static int read_at(void *ctx, uint64_t lba, void *data, size_t bytes)
{
    int fd = *(int *)ctx;
    uint8_t *p = data;
    uint64_t offset;
    off_t pos;
    ssize_t n;
    if (lba > (INT64_MAX - MINIX_GPT_MAX_TABLE) / MINIX_GPT_SECTOR) return 0;
    offset = lba * MINIX_GPT_SECTOR;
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

int gpt_probe(const char *path, const char *size, const char *id)
{
    uint8_t guid[16];
    struct minix_gpt g={0};
    uint64_t sectors, first=0, count=0;
    char *end;
    int fd=-1, result=1;
    unsigned i;
    if (!size[0] || strspn(size,"0123456789")!=strlen(size) ||
        strlen(id)!=32 || strspn(id,"0123456789abcdef")!=32) goto out;
    errno=0; sectors=strtoull(size,&end,10);
    if (errno || *end || sectors<34 ||
        sectors>(INT64_MAX-MINIX_GPT_MAX_TABLE)/MINIX_GPT_SECTOR) goto out;
    for (i=0;i<16;i++) {
        char hex[3]={id[2*i],id[2*i+1],0};
        guid[i]=(uint8_t)strtoul(hex,NULL,16);
    }
    if (!minix_gpt_nonzero(guid,16)) goto out;
    fd=open(path,O_RDONLY);
    if (fd<0 || !minix_gpt_scan(read_at,&fd,sectors,&g)) goto out;
    for (i=0;i<g.count;i++) {
        const uint8_t *p=g.entries+(size_t)i*g.stride;
        if (!memcmp(p,esp_type,16) && !memcmp(p+16,guid,16)) {
            first=minix_gpt_le64(p+32);
            count=minix_gpt_le64(p+40)-first+1;
            break;
        }
    }
    if (!count) goto out;
    printf("%" PRIu64 " %" PRIu64 "\n",first,count);
    result=0;
out:
    if (fd>=0) close(fd);
    minix_gpt_release(&g);
    if (result) fprintf(stderr,"GPT audit refused invalid, inconsistent or unmatched ESP identity\n");
    return result;
}

/* Private, provisional project partition type GUIDs, not filesystem IDs.
 * Fixed profile: ESP / root / home / usr in GPT slots 1..4. */
static const uint8_t minix_roles[3][16] = {
    {0x4b,0x2e,0x7d,0x5e,0x60,0x4c,0x60,0x4f,0x88,0xb4,0x09,0xb2,0x96,0xdd,0x3a,0xe2},
    {0xa7,0x1a,0xda,0xe1,0x78,0x93,0x63,0x4d,0x93,0x0a,0xcb,0xd4,0xf6,0x10,0xef,0x5c},
    {0x76,0xb6,0xa1,0xc6,0x69,0x73,0x8e,0x46,0xa3,0xf5,0x41,0x3b,0x0b,0x66,0xef,0x87}
};

static int disk_sectors(int fd, uint64_t *sectors)
{
    struct stat st;
    uint64_t bytes;
    if (fstat(fd,&st)) return 0;
    if (S_ISREG(st.st_mode)) {
        if (st.st_size <= 0) return 0;
        bytes=(uint64_t)st.st_size;
    } else {
#if defined(__minix) || defined(__minix__)
        struct part_geom geom;
        if (ioctl(fd,DIOCGETP,&geom) || geom.base != 0) return 0;
        bytes=geom.size;
#else
        return 0;
#endif
    }
    if (bytes % MINIX_GPT_SECTOR) return 0;
    *sectors=bytes/MINIX_GPT_SECTOR;
    return *sectors >= 34;
}

int gpt_root_disk(const char *path, const char *id)
{
    uint8_t guid[16], sector[2048];
    struct minix_gpt g={0};
    uint64_t sectors;
    int fd=-1, result=-1, protective=0;
    unsigned i;
    ssize_t n;

    if (strlen(id)!=32 || strspn(id,"0123456789abcdef")!=32)
        return -1;
    for (i=0;i<16;i++) {
        char hex[3]={id[2*i],id[2*i+1],0};
        guid[i]=(uint8_t)strtoul(hex,NULL,16);
    }
    if (!minix_gpt_nonzero(guid,16)) return -1;
    fd=open(path,O_RDONLY);
    if (fd<0)
        return (errno==ENXIO || errno==ENODEV || errno==ENOENT)?0:-1;
    do { n=read(fd,sector,sizeof(sector)); } while (n<0 && errno==EINTR);
    if (n<512) goto done;
    if (sector[510]==0x55 && sector[511]==0xaa)
        for (i=0;i<4;i++) if (sector[450+16*i]==0xee) protective=1;
    if (!protective) { result=0; goto done; }
    if (!disk_sectors(fd,&sectors) || !minix_gpt_scan(read_at,&fd,sectors,&g))
        goto done;
    /* A GUID on an unrelated GPT disk does not match. The exact matching
     * ESP must have the expected type and slot; never fall back to MBR. */
    for (i=0;i<g.count;i++) {
        const uint8_t *e=g.entries+(size_t)i*g.stride;
        if (minix_gpt_nonzero(e,16) && !memcmp(e+16,guid,16)) break;
    }
    if (i==g.count) { result=0; goto done; }
    if (i!=0 || g.count<4 || memcmp(g.entries,esp_type,16)) goto done;
    for (i=1;i<4;i++)
        if (memcmp(g.entries+(size_t)i*g.stride,minix_roles[i-1],16))
            goto done;
    for (i=4;i<g.count;i++)
        if (minix_gpt_nonzero(g.entries+(size_t)i*g.stride,16))
            goto done;
    result=1;
done:
    minix_gpt_release(&g);
    close(fd);
    return result;
}
