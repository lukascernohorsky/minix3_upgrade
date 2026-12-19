#include <sys/types.h>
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
