/*
 * Native four-partition MINIX GPT installer helper.
 * Reads and writes only aligned 512-byte logical sectors. This is not a
 * general partition editor: creation requires blank metadata and a
 * dedicated, explicitly confirmed whole disk. Inspection never writes.
 */
#include <sys/types.h>
#include <sys/stat.h>
#include <sys/ioctl.h>
#include <stdint.h>
#include <inttypes.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <minix/gpt_layout.h>
#if defined(__minix) || defined(__minix__)
#include <minix/partition.h>
#define NATIVE_MINIX 1
#endif

#define SECTOR MINIX_GPT_SECTOR
#define ALIGN UINT64_C(2048)
#define NENTRIES 128U
#define ENTRY_SIZE 128U
#define TABLE_BYTES (NENTRIES * ENTRY_SIZE)
#define TABLE_SECTORS (TABLE_BYTES / SECTOR)
#define FIRST_USABLE (2 + TABLE_SECTORS)
#define ESP_SECTORS (64 * ALIGN)

struct disk {
    int fd, block;
    uint64_t sectors;
};
struct profile {
    uint64_t first[4], count[4];
    uint8_t id[5][16]; /* disk GUID, then four partition GUIDs */
};

static int exact_io(struct disk *d, uint64_t lba, void *data, size_t bytes,
    int writing)
{
    uint8_t *p=data;
    ssize_t n;
    uint64_t off;
    if (bytes%SECTOR || lba>d->sectors || bytes/SECTOR>d->sectors-lba)
        return 0;
    off=lba*SECTOR;
    while (bytes) {
        do {
            n=writing?pwrite(d->fd,p,bytes,(off_t)off):
                pread(d->fd,p,bytes,(off_t)off);
        } while (n<0 && errno==EINTR);
        if (n<=0 || (size_t)n>bytes || n%SECTOR) return 0;
        off+=(uint64_t)n; p+=n; bytes-=(size_t)n;
    }
    return 1;
}

static int read_blocks(void *ctx,uint64_t lba,void *data,size_t bytes)
{
    return exact_io(ctx,lba,data,bytes,0);
}

static int write_blocks(struct disk *d,uint64_t lba,void *data,size_t bytes)
{
    return exact_io(d,lba,data,bytes,1);
}

static int disk_open(struct disk *d,const char *path,int writing)
{
    struct stat st;
    uint64_t bytes;
    int flags=writing?O_RDWR:O_RDONLY;
#ifdef O_NOFOLLOW
    flags|=O_NOFOLLOW;
#endif
    d->fd=open(path,flags);
    if (d->fd<0 || fstat(d->fd,&st)) return 0;
    d->block=0;
    if (S_ISREG(st.st_mode)) {
        if (st.st_size<=0) return 0;
        bytes=(uint64_t)st.st_size;
    } else {
#ifdef NATIVE_MINIX
        struct part_geom geom;
        /* Whole controller-0 device only, never a partition or alias. */
        if (!S_ISBLK(st.st_mode) || strlen(path)!=9 ||
            memcmp(path,"/dev/c0d",8) || path[8]<'0' || path[8]>'7' ||
            ioctl(d->fd,DIOCGETP,&geom) || geom.base!=0)
            return 0;
        d->block=1;
        bytes=geom.size;
#else
        return 0; /* Host fixtures operate on regular files only. */
#endif
    }
    if (bytes%SECTOR || bytes>INT64_MAX ||
        (uint64_t)(off_t)bytes!=bytes) return 0;
    d->sectors=bytes/SECTOR;
    return d->sectors>=4*ALIGN;
}

static int exclusive_disk(struct disk *d)
{
#ifdef NATIVE_MINIX
    if (d->block) {
        int count=0;
        /* ATA/AHCI count opens of all minors of this physical disk. */
        return !ioctl(d->fd,DIOCOPENCT,&count) && count==1;
    }
#else
    (void)d;
#endif
    return 1;
}

static int durable(struct disk *d)
{
#ifdef NATIVE_MINIX
    if (d->block) return !ioctl(d->fd,DIOCFLUSH,NULL);
#endif
    return !fsync(d->fd);
}

static int blank_range(struct disk *d,uint64_t lba,uint64_t sectors)
{
    uint8_t data[32*SECTOR];
    while (sectors) {
        size_t n=sectors>32?32:(size_t)sectors;
        if (!read_blocks(d,lba,data,n*SECTOR) ||
            minix_gpt_nonzero(data,n*SECTOR)) return 0;
        lba+=n; sectors-=n;
    }
    return 1;
}

static int blank_disk(struct disk *d)
{
    uint8_t sector[SECTOR];
    /* Do not begin metadata writes unless the transport can service a
     * single 512-byte logical sector at a non-4KiB offset. */
    return read_blocks(d,1,sector,sizeof(sector)) &&
        !minix_gpt_nonzero(sector,sizeof(sector)) &&
        blank_range(d,0,ALIGN) &&
        blank_range(d,d->sectors-ALIGN,ALIGN);
}

static int mib(const char *arg,uint64_t *n)
{
    char *end;
    unsigned long long m;
    if (!arg[0] || strspn(arg,"0123456789")!=strlen(arg)) return 0;
    errno=0; m=strtoull(arg,&end,10);
    if (errno || *end || !m || m>UINT64_MAX/ALIGN) return 0;
    *n=(uint64_t)m*ALIGN;
    return 1;
}

static int plan(struct disk *d,const char *root,const char *home,
    const char *usr,struct profile *p)
{
    uint64_t end,minusr;
    memset(p,0,sizeof(*p));
    if (!mib(root,&p->count[1]) || !mib(home,&p->count[2]) ||
        !mib(usr,&minusr)) return 0;
    p->first[0]=ALIGN;
    p->count[0]=ESP_SECTORS;
    end=(d->sectors/ALIGN-1)*ALIGN; /* leave at least 1 MiB at end */
    for (unsigned i=0;i<3;i++) {
        if (p->first[i]>=end || p->count[i]>end-p->first[i]) return 0;
        p->first[i+1]=p->first[i]+p->count[i];
    }
    if (p->first[3]>=end || minusr>end-p->first[3]) return 0;
    p->count[3]=end-p->first[3];
    return 1;
}

static void put32(uint8_t *p,uint32_t v)
{
    for (unsigned i=0;i<4;i++) p[i]=(uint8_t)(v>>(i*8));
}

static void put64(uint8_t *p,uint64_t v)
{
    for (unsigned i=0;i<8;i++) p[i]=(uint8_t)(v>>(i*8));
}

static int random_ids(struct profile *p)
{
    int fd=open("/dev/urandom",O_RDONLY);
    if (fd<0) return 0;
    for (unsigned i=0;i<5;i++) {
        size_t got=0;
        while (got<16) {
            ssize_t n=read(fd,p->id[i]+got,16-got);
            if (n<0 && errno==EINTR) continue;
            if (n<=0) { close(fd); return 0; }
            got+=(size_t)n;
        }
        /* UUID v4 and RFC variant, in EFI byte order. */
        p->id[i][7]=(uint8_t)((p->id[i][7]&15)|0x40);
        p->id[i][8]=(uint8_t)((p->id[i][8]&63)|0x80);
        for (unsigned j=0;j<i;j++)
            if (!memcmp(p->id[i],p->id[j],16)) { close(fd); return 0; }
    }
    return !close(fd);
}

static void header(uint8_t *h,struct disk *d,const struct profile *p,
    int backup,uint32_t crc)
{
    uint64_t last=d->sectors-1;
    memset(h,0,SECTOR);
    memcpy(h,"EFI PART",8);
    put32(h+8,0x00010000);
    put32(h+12,92);
    put64(h+24,backup?last:1);
    put64(h+32,backup?1:last);
    put64(h+40,FIRST_USABLE);
    put64(h+48,last-TABLE_SECTORS-1);
    memcpy(h+56,p->id[0],16);
    put64(h+72,backup?last-TABLE_SECTORS:2);
    put32(h+80,NENTRIES);
    put32(h+84,ENTRY_SIZE);
    put32(h+88,crc);
    put32(h+16,minix_gpt_crc32(h,92));
}

static int inspect(struct disk *d,struct profile *p)
{
    struct minix_gpt g;
    uint64_t end=(d->sectors/ALIGN-1)*ALIGN;
    unsigned i;
    int ok=0;

    memset(p,0,sizeof(*p));
    if (!minix_gpt_scan(read_blocks,d,d->sectors,&g)) return 0;
    if (g.count<4) goto done;
    memcpy(p->id[0],g.guid,16);
    for (i=0;i<4;i++) {
        const uint8_t *e=g.entries+(size_t)i*g.stride;
        if (memcmp(e,minix_gpt_role_type(i),16)) goto done;
        memcpy(p->id[i+1],e+16,16);
        p->first[i]=minix_gpt_le64(e+32);
        p->count[i]=minix_gpt_le64(e+40)-p->first[i]+1;
        if (p->first[i]%ALIGN || p->count[i]%ALIGN || !p->count[i] ||
            p->first[i]!=(i?p->first[i-1]+p->count[i-1]:ALIGN))
            goto done;
    }
    if (p->count[0]!=ESP_SECTORS || p->first[3]+p->count[3]!=end)
        goto done;
    for (i=4;i<g.count;i++)
        if (minix_gpt_nonzero(g.entries+(size_t)i*g.stride,16))
            goto done;
    ok=1;
done:
    minix_gpt_release(&g);
    return ok;
}

static int create(struct disk *d,struct profile *p)
{
    static const char *const labels[]={"EFI System","MINIX root","MINIX home","MINIX usr"};
    uint8_t table[TABLE_BYTES]={0}, h[SECTOR], mbr[SECTOR]={0};
    struct profile check;
    uint32_t crc;
    uint64_t last=d->sectors-1;

    if (!exclusive_disk(d) || !blank_disk(d) || !random_ids(p) ||
        !exclusive_disk(d)) return 0;
    for (unsigned i=0;i<4;i++) {
        uint8_t *e=table+i*ENTRY_SIZE;
        memcpy(e,minix_gpt_role_type(i),16);
        memcpy(e+16,p->id[i+1],16);
        put64(e+32,p->first[i]);
        put64(e+40,p->first[i]+p->count[i]-1);
        for (size_t j=0;labels[i][j];j++) e[56+2*j]=(uint8_t)labels[i][j];
    }
    crc=minix_gpt_crc32(table,sizeof(table));
    /* Write backup first, then primary. Do not publish the protective
     * MBR until both copies have been flushed. Failed writes are errors,
     * not automatic destructive recovery or power-loss atomicity. */
    header(h,d,p,1,crc);
    if (!write_blocks(d,last-TABLE_SECTORS,table,sizeof(table)) ||
        !write_blocks(d,last,h,sizeof(h)) || !durable(d)) return 0;
    header(h,d,p,0,crc);
    if (!write_blocks(d,2,table,sizeof(table)) ||
        !write_blocks(d,1,h,sizeof(h)) || !durable(d)) return 0;
    mbr[448]=2; mbr[450]=0xee;
    mbr[451]=mbr[452]=mbr[453]=0xff;
    put32(mbr+454,1);
    put32(mbr+458,last>UINT32_MAX?UINT32_MAX:(uint32_t)last);
    mbr[510]=0x55; mbr[511]=0xaa;
    if (!write_blocks(d,0,mbr,sizeof(mbr)) || !durable(d) ||
        !inspect(d,&check)) return 0;
    return !memcmp(p,&check,sizeof(*p));
}

static void show(const struct profile *p,int identity)
{
    printf("%" PRIu64 " %" PRIu64 " %" PRIu64 " %" PRIu64,
        p->count[0],p->count[1],p->count[2],p->count[3]);
    if (identity) {
        putchar(' ');
        for (unsigned i=0;i<16;i++) printf("%02x",p->id[1][i]);
    }
    putchar('\n');
}

int main(int argc,char **argv)
{
    struct disk d={.fd=-1};
    struct profile p;
    int mode=-1,ok=0;
    if (argc==3 && !strcmp(argv[1],"inspect")) mode=0;
    if (argc==6 && !strcmp(argv[1],"plan")) mode=1;
    if (argc==7 && !strcmp(argv[1],"create") && !strcmp(argv[2],argv[6])) mode=2;
    if (mode<0) {
        fprintf(stderr,"usage: gptsetup inspect disk\n"
            "       gptsetup plan disk root-MiB home-MiB usr-min-MiB\n"
            "       gptsetup create disk root-MiB home-MiB usr-min-MiB confirm-disk\n");
        return 1;
    }
    if (!disk_open(&d,argv[2],mode==2)) goto done;
    if (mode==0) ok=inspect(&d,&p);
    else if (plan(&d,argv[3],argv[4],argv[5],&p))
        ok=mode==1 || create(&d,&p);
done:
    if (d.fd>=0 && close(d.fd)) ok=0;
    if (!ok) {
        fprintf(stderr,"gptsetup refused invalid, busy, nonblank, undersized or unreadable target; "
            "after an I/O failure metadata may be incomplete\n");
        return 1;
    }
    show(&p,mode!=1);
    return 0;
}
