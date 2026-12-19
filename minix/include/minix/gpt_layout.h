#ifndef _MINIX_GPT_LAYOUT_H
#define _MINIX_GPT_LAYOUT_H

/* Shared, read-only GPT validation for 512-byte logical sectors.
 * No disk I/O or sector-size assumption beyond the callback contract. */
#include <stdint.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>

typedef int (*minix_gpt_reader)(void *, uint64_t, void *, size_t);

#define MINIX_GPT_SECTOR 512
#define MINIX_GPT_MAX_TABLE (1024U * 1024)
/* Private MINIX UEFI installation profile: ESP, root, home, usr.
 * Type GUIDs are stored in on-disk EFI byte order. */
static inline const uint8_t *
minix_gpt_role_type(unsigned slot)
{
    static const uint8_t types[4][16] = {
        {0x28,0x73,0x2a,0xc1,0x1f,0xf8,0xd2,0x11,0xba,0x4b,0x00,0xa0,0xc9,0x3e,0xc9,0x3b},
        {0x4b,0x2e,0x7d,0x5e,0x60,0x4c,0x60,0x4f,0x88,0xb4,0x09,0xb2,0x96,0xdd,0x3a,0xe2},
        {0xa7,0x1a,0xda,0xe1,0x78,0x93,0x63,0x4d,0x93,0x0a,0xcb,0xd4,0xf6,0x10,0xef,0x5c},
        {0x76,0xb6,0xa1,0xc6,0x69,0x73,0x8e,0x46,0xa3,0xf5,0x41,0x3b,0x0b,0x66,0xef,0x87}
    };
    return slot < 4 ? types[slot] : NULL;
}

struct minix_gpt {
    uint64_t first, last, table;
    uint32_t count, stride, crc;
    uint8_t guid[16], *entries;
};

static inline uint32_t minix_gpt_le32(const uint8_t *p)
{
    return p[0] | (uint32_t)p[1]<<8 | (uint32_t)p[2]<<16 | (uint32_t)p[3]<<24;
}
static inline uint64_t minix_gpt_le64(const uint8_t *p)
{
    return minix_gpt_le32(p) | (uint64_t)minix_gpt_le32(p+4)<<32;
}
static inline uint32_t minix_gpt_crc32(const uint8_t *p, size_t n)
{
    uint32_t v = UINT32_MAX;
    unsigned i;
    while (n--) {
        v ^= *p++;
        for (i=0;i<8;i++) v = (v>>1) ^ ((0U-(v&1)) & UINT32_C(0xedb88320));
    }
    return ~v;
}
static inline int minix_gpt_nonzero(const uint8_t *p, size_t n)
{
    while (n--) if (*p++) return 1;
    return 0;
}
static inline int
minix_gpt_load(minix_gpt_reader read_blocks, void *ctx, uint64_t sectors,
    int backup, struct minix_gpt *g)
{
    uint8_t h[MINIX_GPT_SECTOR];
    uint64_t here=backup?sectors-1:1, other=backup?1:sectors-1, blocks;
    uint32_t length, check;
    size_t bytes;
    if (!read_blocks(ctx,here,h,sizeof(h)) || memcmp(h,"EFI PART",8) ||
        minix_gpt_le32(h+8)!=0x00010000 || minix_gpt_le64(h+24)!=here || minix_gpt_le64(h+32)!=other)
        return 0;
    length=minix_gpt_le32(h+12); check=minix_gpt_le32(h+16);
    if (length<92 || length>MINIX_GPT_SECTOR || minix_gpt_le32(h+20)!=0) return 0;
    memset(h+16,0,4);
    if (minix_gpt_crc32(h,length)!=check) return 0;
    g->first=minix_gpt_le64(h+40); g->last=minix_gpt_le64(h+48);
    memcpy(g->guid,h+56,16);
    g->table=minix_gpt_le64(h+72); g->count=minix_gpt_le32(h+80);
    g->stride=minix_gpt_le32(h+84); g->crc=minix_gpt_le32(h+88);
    if (g->first<2 || g->first>g->last || g->last>=sectors-1 ||
        !minix_gpt_nonzero(g->guid,16) || !g->count || g->count>4096 ||
        g->stride<128 || g->stride%128 || g->stride>MINIX_GPT_MAX_TABLE/g->count)
        return 0;
    bytes=(size_t)g->count*g->stride;
    blocks=(bytes+MINIX_GPT_SECTOR-1)/MINIX_GPT_SECTOR;
    if ((!backup && (g->table<2 || g->table>g->first || blocks>g->first-g->table)) ||
        (backup && (g->table<=g->last || g->table>=here || blocks>here-g->table)))
        return 0;
    /* Block devices may require aligned transfer lengths. CRC only the
     * defined entry bytes, not sector padding. */
    g->entries=malloc((size_t)blocks*MINIX_GPT_SECTOR);
    return g->entries && read_blocks(ctx,g->table,g->entries,(size_t)blocks*MINIX_GPT_SECTOR) &&
        minix_gpt_crc32(g->entries,bytes)==g->crc;
}

/* Validate all populated entries before publishing any geometry. */
static inline int
minix_gpt_entries_valid(const struct minix_gpt *g)
{
    uint32_t i,j;
    for (i=0;i<g->count;i++) {
        const uint8_t *p=g->entries+(size_t)i*g->stride;
        uint64_t a,b;
        if (!minix_gpt_nonzero(p,16)) continue;
        a=minix_gpt_le64(p+32); b=minix_gpt_le64(p+40);
        if (a<g->first || b>g->last || a>b ||
            !minix_gpt_nonzero(p+16,16)) return 0;
        for (j=0;j<i;j++) {
            const uint8_t *q=g->entries+(size_t)j*g->stride;
            if (!minix_gpt_nonzero(q,16)) continue;
            if (!memcmp(p+16,q+16,16) ||
                (a<=minix_gpt_le64(q+40) && b>=minix_gpt_le64(q+32)))
                return 0;
        }
    }
    return 1;
}

static inline void
minix_gpt_release(struct minix_gpt *g)
{
    free(g->entries);
    memset(g,0,sizeof(*g));
}

/* Read exact multiples of 512 bytes using a caller-supplied read-only
 * transport. Both copies must agree. On success the caller owns entries. */
static inline int
minix_gpt_scan(minix_gpt_reader read_blocks, void *ctx, uint64_t sectors,
    struct minix_gpt *out)
{
    uint8_t mbr[MINIX_GPT_SECTOR];
    struct minix_gpt a={0}, b={0};
    int ok=0;

    memset(out,0,sizeof(*out));
    if (sectors < 34 || sectors > UINT64_MAX/MINIX_GPT_SECTOR ||
        !read_blocks(ctx,0,mbr,sizeof(mbr)) ||
        mbr[510]!=0x55 || mbr[511]!=0xaa || mbr[450]!=0xee ||
        minix_gpt_le32(mbr+454)!=1 ||
        minix_gpt_le32(mbr+458)!=(sectors-1>UINT32_MAX?UINT32_MAX:sectors-1) ||
        minix_gpt_nonzero(mbr+462,48))
        goto done;

    if (!minix_gpt_load(read_blocks,ctx,sectors,0,&a) ||
        !minix_gpt_load(read_blocks,ctx,sectors,1,&b) ||
        a.first!=b.first || a.last!=b.last || memcmp(a.guid,b.guid,16) ||
        a.count!=b.count || a.stride!=b.stride || a.crc!=b.crc ||
        memcmp(a.entries,b.entries,(size_t)a.count*a.stride) ||
        !minix_gpt_entries_valid(&a)) goto done;

    *out=a;
    a.entries=NULL;
    ok=1;
done:
    minix_gpt_release(&a);
    minix_gpt_release(&b);
    return ok;
}
#endif
