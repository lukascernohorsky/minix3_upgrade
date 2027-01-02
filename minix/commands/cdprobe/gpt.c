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
        if (!memcmp(p,minix_gpt_role_type(0),16) && !memcmp(p+16,guid,16)) {
            first=minix_gpt_le64(p+32);
            count=minix_gpt_le64(p+40)-first+1;
            break;
        }
    }
    if (!count) goto out;
    result=0;
out:
    if (fd>=0 && close(fd)<0) result=1;
    minix_gpt_release(&g);
    if (result) fprintf(stderr,"GPT audit refused invalid, inconsistent or unmatched ESP identity\n");
    else printf("%" PRIu64 " %" PRIu64 "\n",first,count);
    return result;
}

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
    if (i!=0 || g.count<4 || memcmp(g.entries,minix_gpt_role_type(0),16)) goto done;
    for (i=1;i<4;i++)
        if (memcmp(g.entries+(size_t)i*g.stride,minix_gpt_role_type(i),16))
            goto done;
    for (i=4;i<g.count;i++)
        if (minix_gpt_nonzero(g.entries+(size_t)i*g.stride,16))
            goto done;
    result=1;
done:
    minix_gpt_release(&g);
    if (close(fd)<0) result=-1;
    return result;
}
