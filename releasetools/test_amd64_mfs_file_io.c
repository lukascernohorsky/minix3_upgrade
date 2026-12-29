/* Host-model normal MFS file fixture. Production read.c and fsdriver
 * local-buffer functions run; disk cache is supplied by local arrays.
 * No remote grant, kernel transfer, or external target is exercised. */
#include "fs.h"
#include <minix/libminixfs.h>
#include "inode.h"
#include <stdio.h>
#include <string.h>

#define BS 1024
struct super_block superblock;
dev_t fs_dev = 1;
int err_code;
static struct inode file;
static struct buf buffers[2];
static unsigned char blocks[2][BS];
static int dirties, zone_clears, reads, prefetches, cached;
static unsigned char output[2*BS];

#define CHECK(x) do { if (!(x)) { printf("MFS file I/O:%d: %s\n", __LINE__, #x); return 1; } } while (0)
void panic(const char *fmt, ...) { (void)fmt; __builtin_trap(); }
void util_stacktrace(void) { __builtin_trap(); }
void __assert13(const char *file, int line, const char *fn, const char *expr)
{ (void)file; (void)line; (void)fn; (void)expr; __builtin_trap(); }

struct inode *find_inode(dev_t dev, ino_t ino)
{
    return dev == fs_dev && ino == file.i_num ? &file : NULL;
}
unsigned int get_block_size(dev_t dev)
{
    if (dev != fs_dev) __builtin_trap();
    return BS;
}
int lmfs_get_block_ino(struct buf **bp, dev_t dev, block64_t block, int how,
    ino_t ino, u64_t off)
{
    if (dev != fs_dev || ino != file.i_num || block < 10 || block > 11 ||
        off != (block-10)*BS) __builtin_trap();
    if (how == PEEK && !cached) return ENOENT;
    *bp = &buffers[block-10];
    reads++;
    return OK;
}
int lmfs_get_block(struct buf **bp, dev_t dev, block64_t block, int how)
{
    (void)bp; (void)dev; (void)block; (void)how;
    __builtin_trap();
}
struct buf *get_block(dev_t dev, block_t block, int how)
{
    (void)dev; (void)block; (void)how;
    __builtin_trap();
}
void lmfs_put_block(struct buf *bp)
{
    if (bp != &buffers[0] && bp != &buffers[1]) __builtin_trap();
}
void lmfs_prefetch(dev_t dev, const block64_t *blockset, unsigned int nblocks)
{
    if (dev != fs_dev || nblocks == 0 || nblocks > 2 ||
        blockset[0] != 10 || (nblocks == 2 && blockset[1] != 11))
        __builtin_trap();
    prefetches++;
    cached = 1;
}
void lmfs_zero_block_ino(dev_t dev, ino_t ino, u64_t off)
{
    (void)dev; (void)ino; (void)off; __builtin_trap();
}
void clear_zone(struct inode *rip, off_t pos, int flag)
{
    (void)rip; (void)pos; (void)flag;
    zone_clears++;
}
struct buf *new_block(struct inode *rip, off_t pos)
{
    (void)rip; (void)pos; __builtin_trap();
}
void zero_block(struct buf *bp)
{
    memset(bp->data, 0, BS);
}
void lmfs_markdirty(struct buf *bp)
{
    if (bp != &buffers[0] && bp != &buffers[1]) __builtin_trap();
    dirties++;
}
long conv4(int nr, long x) { (void)nr; (void)x; __builtin_trap(); }
/* The actual local-buffer copy functions must never request remote IPC. */
int sys_safecopyfrom(endpoint_t ep, cp_grant_id_t g, vir_bytes o,
    vir_bytes addr, size_t count)
{
    (void)ep; (void)g; (void)o; (void)addr; (void)count;
    __builtin_trap();
}
int sys_safecopyto(endpoint_t ep, cp_grant_id_t g, vir_bytes o,
    vir_bytes addr, size_t count)
{
    (void)ep; (void)g; (void)o; (void)addr; (void)count;
    __builtin_trap();
}
int sys_safememset(endpoint_t ep, cp_grant_id_t g, vir_bytes o,
    int pattern, size_t count)
{
    (void)ep; (void)g; (void)o; (void)pattern; (void)count;
    __builtin_trap();
}

static void setup(void)
{
    memset(&file, 0, sizeof(file));
    memset(&superblock, 0, sizeof(superblock));
    superblock.s_block_size = BS;
    superblock.s_max_size = 2*BS;
    file.i_mode = I_REGULAR;
    file.i_sp = &superblock;
    file.i_size = BS + 25;
    file.i_dev = fs_dev;
    file.i_num = 7;
    file.i_ndzones = V2_NR_DZONES;
    file.i_zone[0] = 10;
    file.i_zone[1] = 11;
    file.i_seek = ISEEK;
    for (int i = 0; i < 2; i++) {
        memset(blocks[i], 'a'+i, BS);
        buffers[i].data = blocks[i];
    }
    memset(output, 'x', sizeof(output));
    dirties = zone_clears = reads = prefetches = 0;
    cached = 0;
}

int main(void)
{
    struct fsdriver_data data = { .endpt = SELF, .ptr = (char *)output,
        .size = sizeof(output) };

    /* Read across block boundary, with the request extending past EOF. */
    setup();
    CHECK(fs_readwrite(file.i_num, &data, 100, BS-5, FSC_READ) == 30);
    CHECK(!memcmp(output, "aaaaa", 5));
    for (int i = 5; i < 30; i++) CHECK(output[i] == 'b');
    CHECK(output[30] == 'x' && prefetches == 1 && file.i_update == ATIME);

    setup();
    CHECK(fs_readwrite(file.i_num, &data, 7, file.i_size, FSC_READ) == 0);
    CHECK(reads == 0 && prefetches == 0 && output[0] == 'x');
    setup();
    file.i_zone[1] = NO_ZONE;
    CHECK(fs_readwrite(file.i_num, &data, 100, BS, FSC_READ) == 25);
    for (int i = 0; i < 25; i++) CHECK(output[i] == 0);
    CHECK(output[25] == 'x');

    /* Empty operations do not mutate inode contents/size or allocation. */
    setup();
    CHECK(fs_readwrite(file.i_num, &data, 0, BS+80, FSC_WRITE) == 0);
    CHECK(file.i_size == BS+25 && zone_clears == 0 && !dirties &&
        !file.i_update && reads == 0);
    CHECK(fs_readwrite(file.i_num, &data, 0, 0, FSC_READ) == 0 &&
        !file.i_update && reads == 0);

    /* A normal short write within the current file changes only its span. */
    setup();
    memcpy(output, "MINIX", 5);
    CHECK(fs_readwrite(file.i_num, &data, 5, BS+2, FSC_WRITE) == 5);
    CHECK(!memcmp(blocks[1]+2, "MINIX", 5) && blocks[1][1] == 'b' &&
        blocks[1][7] == 'b' && dirties == 1 && file.i_size == BS+25);
    setup();
    CHECK(fs_readwrite(file.i_num, &data, 2, 2*BS-1, FSC_WRITE) == EFBIG);
    CHECK(fs_readwrite(file.i_num, &data, 0, 2*BS+1, FSC_WRITE) == EFBIG);
    CHECK(!dirties && !zone_clears && file.i_size == BS+25);
    puts("PASS: actual MFS normal file read/EOF/hole and write accounting");
    return 0;
}
