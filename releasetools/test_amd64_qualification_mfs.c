/* Read only the fixed, generated qualification ramdisk format; this is
 * an independent content comparison, not a general filesystem reader. */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { block = 4096, blocks = 128, image_size = block * blocks };
static unsigned char image[image_size];

static void fail(const char *what)
{
    fprintf(stderr, "qualification MFS: %s\n", what);
    exit(1);
}
static unsigned u16(const unsigned char *p)
{
    return (unsigned)p[0] | (unsigned)p[1] << 8;
}
static uint32_t u32(const unsigned char *p)
{
    return (uint32_t)p[0] | (uint32_t)p[1] << 8 |
        (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24;
}
static const unsigned char *zone(uint32_t number)
{
    if (number < 5 || number >= blocks) fail("zone outside fixture");
    return image + number * block;
}
static const unsigned char *inode(unsigned number)
{
    if (!number || number > 32) fail("inode outside fixture");
    return image + 4*block + (number-1)*64;
}
static unsigned lookup(unsigned number, const char *name)
{
    const unsigned char *i = inode(number);
    unsigned size = u32(i+8);
    if ((u16(i)&0170000)!=0040000 || size > block || size%64)
        fail("directory format");
    const unsigned char *data = zone(u32(i+24));
    for (unsigned off=0; off<size; off+=64) {
        if (memchr(data+off+4,0,60) &&
            !strcmp((const char *)data+off+4,name)) return u32(data+off);
    }
    fail("expected directory entry not found");
    return 0;
}
static void compare_file(unsigned number, const char *path)
{
    const unsigned char *i = inode(number);
    uint32_t size=u32(i+8), left=size;
    unsigned char buf[block];
    FILE *f=fopen(path,"rb");
    if (!f || (u16(i)&0170000)!=0100000 || !size ||
        size > image_size) fail("file format");
    for (unsigned k=0; left; ++k) {
        uint32_t z;
        if (k<7) z=u32(i+24+4*k);
        else {
            if (k-7>=block/4) fail("single indirect limit");
            z=u32(zone(u32(i+24+4*7))+4*(k-7));
        }
        unsigned n=left>block ? block : left;
        if (fread(buf,1,n,f)!=n || memcmp(buf,zone(z),n))
            fail("file content mismatch");
        left-=n;
    }
    if (fgetc(f)!=EOF || ferror(f) || fclose(f)) fail("file size mismatch");
}
int main(int argc,char **argv)
{
    if (argc!=4) fail("usage: IMAGE MFS_ELF MARKER");
    FILE *f=fopen(argv[1],"rb");
    if (!f || fread(image,1,sizeof image,f)!=sizeof image ||
        fgetc(f)!=EOF || ferror(f) || fclose(f)) fail("image size");
    const unsigned char *s=image+1024;
    if (u32(s)!=32 || u16(s+6)!=1 || u16(s+8)!=1 ||
        u16(s+10)!=5 || u16(s+12)!=0 || u32(s+20)!=blocks ||
        u16(s+24)!=0x4d5a || u16(s+28)!=block)
        fail("unexpected fixture superblock");
    unsigned service=lookup(1,"service");
    compare_file(lookup(service,"mfs"),argv[2]);
    compare_file(lookup(1,"marker"),argv[3]);
    const unsigned char *console=inode(lookup(lookup(1,"dev"),"console"));
    if ((u16(console)&0177777)!=0020600 || u32(console+24)!=0x400)
        fail("console character device identity");
    puts("PASS: actual MFS directory, direct and indirect file data match fixture inputs");
    puts("PASS: actual qualification /dev/console character device");
    return 0;
}
