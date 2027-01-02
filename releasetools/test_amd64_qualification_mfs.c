/* Read only the fixed, generated qualification ramdisk format; this is
 * an independent content comparison, not a general filesystem reader. */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { block = 4096, maxblocks = 4096 };
static unsigned char image[block * maxblocks], used[maxblocks];
static unsigned blocks, limit, first_zone;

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
    if (number < first_zone || number >= blocks) fail("zone outside fixture");
    if (used[number]++) fail("zone used twice");
    return image + number * block;
}
static const unsigned char *inode(unsigned number)
{
    if (!number || number > limit) fail("inode outside fixture");
    return image + 4*block + (number-1)*64;
}
static void compare_file(unsigned number, const char *path)
{
    const unsigned char *i = inode(number);
    uint32_t size=u32(i+8), left=size;
    unsigned char buf[block];
    FILE *f=fopen(path,"rb");
    if (!f || (u16(i)&0170000)!=0100000 || !size ||
        size > blocks*block) fail("file format");
    const unsigned char *indirect = left > 7*block ? zone(u32(i+52)) : NULL;
    for (unsigned k=0; left; ++k) {
        uint32_t z;
        if (k<7) z=u32(i+24+4*k);
        else {
            if (k-7>=block/4) fail("single indirect limit");
            z=u32(indirect+4*(k-7));
        }
        unsigned n=left>block ? block : left;
        if (fread(buf,1,n,f)!=n || memcmp(buf,zone(z),n))
            fail("file content mismatch");
        left-=n;
    }
    if (fgetc(f)!=EOF || ferror(f) || fclose(f)) fail("file size mismatch");
}
struct item {
    unsigned parent;
    const char *name;
    unsigned mode, gid, value; /* argv index for files, rdev for devices */
};
#define DIR(p,n) {p,n,0040755,0,0}
#define BIN(p,n,a) {p,n,0100755,0,a}
#define CFG(p,n,a) {p,n,0100644,0,a}
static const struct item shell_tree[] = {
    {0,NULL,0,0,0}, DIR(1,"."), DIR(1,"service"), BIN(2,"mfs",2),
    CFG(1,"marker",3), DIR(1,"dev"), {5,"console",0020600,0,0x400},
    {5,"null",0020666,2,0x103}, {5,"tty",0020666,0,0x500},
    {5,"ttyc1",0020600,4,0x401}, {5,"ttyc2",0020600,4,0x402},
    {5,"ttyc3",0020600,4,0x403}, DIR(1,"bin"), BIN(12,"sh",4),
    DIR(1,"sbin"), BIN(14,"init",5), DIR(1,"usr"), DIR(16,"libexec"),
    BIN(17,"getty",6), DIR(1,"etc"), CFG(19,"ttys",7),
    CFG(19,"gettytab",8), BIN(19,"rc",9), CFG(19,"rc.subr",10),
    CFG(19,"rc.conf",11), BIN(19,"rc.minix",12), DIR(19,"defaults"),
    CFG(26,"rc.conf",13), DIR(19,"rc.d"), BIN(28,"minixrc",14),
    DIR(1,"var"), DIR(30,"run"), DIR(1,"tmp")
};
/* Separate expected tree. A fifth builder input selects this layout. */
#define EMPTY(p,n) {p,n,0100644,0,0}
static const struct item login_tree[] = {
    {0,NULL,0,0,0}, DIR(1,"."), DIR(1,"service"), BIN(2,"mfs",2),
    CFG(1,"marker",3), DIR(1,"dev"), {5,"console",0020600,0,0x400},
    {5,"null",0020666,2,0x103}, {5,"tty",0020666,0,0x500},
    {5,"ttyc1",0020600,4,0x401}, {5,"ttyc2",0020600,4,0x402},
    {5,"ttyc3",0020600,4,0x403}, DIR(1,"bin"), BIN(12,"sh",4),
    BIN(12,"sleep",17), BIN(12,"sysenv",18), BIN(12,"expr",19),
    BIN(12,"stty",20), DIR(1,"sbin"), BIN(18,"init",5),
    BIN(18,"rcorder",15), DIR(1,"usr"), DIR(21,"libexec"),
    BIN(22,"getty",6), DIR(21,"bin"), {24,"login",0104555,0,16},
    DIR(1,"etc"), CFG(26,"ttys",7), CFG(26,"gettytab",8), BIN(26,"rc",9),
    CFG(26,"rc.subr",10), CFG(26,"rc.conf",11), BIN(26,"rc.minix",12),
    DIR(26,"defaults"), CFG(33,"rc.conf",13), DIR(26,"rc.d"),
    BIN(35,"minixrc",14), CFG(26,"passwd",21), {26,"master.passwd",0100600,0,22},
    CFG(26,"pwd.db",23), {26,"spwd.db",0100600,0,24}, CFG(26,"group",25),
    CFG(26,"nsswitch.conf",26), CFG(26,"shells",27),
    DIR(1,"var"), DIR(44,"run"), EMPTY(45,"utmp"), EMPTY(45,"utmpx"),
    DIR(44,"log"), EMPTY(48,"wtmp"), EMPTY(48,"wtmpx"), EMPTY(48,"lastlog"),
    DIR(1,"tmp"), DIR(1,"home"), {53,"bootqa",0040700,1001,0},
    {1,"root",0040700,0,0}
};
static struct item startup_tree[129];
static const char *const startup_names[] = {
    "date", "cat", "mkdir", "rm", "mv", "chmod", "hostname", "sync", "ps", "printroot", "ramdisk", "mount", "umount", "readclock"
};
static unsigned startup_tree_init(unsigned usr_extra, unsigned sbin_extra,
    unsigned ps_extra, unsigned rc_extra, unsigned root_extra, unsigned tools_extra,
    unsigned boot_extra, unsigned storage_extra)
{
    static const char *const usr_names[] = {"id", "uname", "fmt", "cut", "wc"};
    enum { dev_insertion=12, insertion=18, sbin_insertion=21, usr_insertion=26, rc_insertion=37, metadata_insertion=44 };
    const unsigned extra=8+ps_extra+root_extra+tools_extra+3*boot_extra;
    const unsigned extended=sbin_extra==5;
    const unsigned metadata_extra=2*boot_extra+7*extended;
    const unsigned full_usr=3+2*tools_extra;
    unsigned old_count=sizeof login_tree/sizeof *login_tree;
    if ((storage_extra!=0 && storage_extra!=4) ||
        (storage_extra && !extended) ||
        tools_extra>1 || (tools_extra && !root_extra) ||
        (usr_extra!=0 && usr_extra!=full_usr) ||
        boot_extra>1 || (boot_extra && !tools_extra) ||
        (sbin_extra!=0 && sbin_extra!=1+3*boot_extra+extended) || (sbin_extra && usr_extra!=full_usr) ||
        ps_extra>1 || (ps_extra && (!sbin_extra || usr_extra!=full_usr)) ||
        rc_extra>1 || (rc_extra && !ps_extra) ||
        root_extra>1 || (root_extra && !rc_extra) ||
        (tools_extra && usr_extra!=full_usr) ||
        old_count+extra+usr_extra+sbin_extra+rc_extra+root_extra+metadata_extra>sizeof startup_tree/sizeof *startup_tree)
        fail("startup inode inventory");
    for (unsigned n=0;n<old_count;n++) {
        unsigned dst=n+(n>=dev_insertion ? root_extra : 0)+(n>=insertion ? extra : 0)+(n>=sbin_insertion ? sbin_extra : 0)+(n>=usr_insertion ? usr_extra : 0)+(n>=rc_insertion ? rc_extra : 0)+(n>=metadata_insertion ? metadata_extra : 0);
        unsigned parent=login_tree[n].parent;
        startup_tree[dst]=login_tree[n];
        startup_tree[dst].parent=parent+(parent>=dev_insertion ? root_extra : 0)+(parent>=insertion ? extra : 0)+
            (parent>=sbin_insertion ? sbin_extra : 0)+(parent>=usr_insertion ? usr_extra : 0)+(parent>=rc_insertion ? rc_extra : 0)+(parent>=metadata_insertion ? metadata_extra : 0);
    }
    if (root_extra) {
        const struct item item={5,"imgrd",0060600,0,0x106};
        startup_tree[dev_insertion]=item;
    }
    for (unsigned n=0;n<extra;n++) {
        const struct item item=BIN(12+root_extra,startup_names[n],28+n);
        startup_tree[insertion+root_extra+n]=item;
    }
    for (unsigned n=0;n<usr_extra;n++) {
        const struct item item=BIN(24+root_extra+extra+sbin_extra,usr_names[n],28+extra+n);
        startup_tree[usr_insertion+root_extra+extra+sbin_extra+n]=item;
    }
    static const char *const sbin_names[]={"sysctl", "fsck", "fsck_mfs", "minix-service", "devmand"};
    for (unsigned n=0;n<sbin_extra;n++) {
        const struct item item=BIN(18+root_extra+extra,sbin_names[n],28+extra+usr_extra+n);
        startup_tree[sbin_insertion+root_extra+extra+n]=item;
    }
    if (rc_extra) {
        const struct item item=BIN(35+root_extra+extra+sbin_extra+usr_extra,"DISKS",28+extra+usr_extra+sbin_extra);
        startup_tree[rc_insertion+root_extra+extra+sbin_extra+usr_extra]=item;
    }
    if (boot_extra) {
        const unsigned dst=metadata_insertion+root_extra+extra+sbin_extra+usr_extra+rc_extra;
        const unsigned parent=26+root_extra+extra+sbin_extra+usr_extra;
        const unsigned arg=28+extra+usr_extra+sbin_extra+rc_extra;
        const struct item fstab=CFG(parent,"fstab",arg), mtab=CFG(parent,"mtab",arg+1);
        startup_tree[dst]=fstab; startup_tree[dst+1]=mtab;
        if (extended) {
            const struct item conf=CFG(parent,"system.conf",arg+2);
            const struct item dir=DIR(parent,"devmand");
            const struct item hub=CFG(dst+3,"usb_hub.cfg",arg+3);
            const struct item storage=CFG(dst+3,"usb_storage.cfg",arg+4);
            const struct item scripts=DIR(dst+3,"scripts");
            const struct item blk=BIN(dst+6,"block",arg+5);
            const struct item chr=BIN(dst+6,"singlechar",arg+6);
            startup_tree[dst+2]=conf;
            startup_tree[dst+3]=dir;
            startup_tree[dst+4]=hub;
            startup_tree[dst+5]=storage;
            startup_tree[dst+6]=scripts;
            startup_tree[dst+7]=blk;
            startup_tree[dst+8]=chr;
        }
    }
    unsigned count=old_count+extra+usr_extra+sbin_extra+rc_extra+root_extra+metadata_extra-1;
    if (extended) {
        static const char *const services[]={
            "rs","vm","pm","sched","vfs","ds","tty","memory","mib","pfs","readclock.drv"
        };
        static const char *const storage[]={"acpi","ahci","devman","pci"};
        const unsigned ordinary=sizeof services/sizeof *services;
        const unsigned nsvc=ordinary+storage_extra;
        if (count+nsvc>=sizeof startup_tree/sizeof *startup_tree)
            fail("service inode inventory");
        /* Insert after MFS, renumbering references to all later parents. */
        for (unsigned n=count;n>3;n--) {
            struct item item=startup_tree[n];
            if (item.parent>3) item.parent+=nsvc;
            startup_tree[n+nsvc]=item;
        }
        for (unsigned n=0;n<ordinary;n++) {
            const struct item item=BIN(2,services[n],60+n);
            startup_tree[4+n]=item;
        }
        for (unsigned n=0;n<storage_extra;n++) {
            const struct item item=BIN(2,storage[n],71+n);
            startup_tree[4+ordinary+n]=item;
        }
        count+=nsvc;
    }
    return count;
}

static unsigned bit(unsigned map,unsigned n)
{
    return (image[map*block+n/8] >> (n%8)) & 1;
}
static void entry(const unsigned char *p,unsigned n,const char *name)
{
    if (u32(p)!=n || !memchr(p+4,0,60) || strcmp((const char *)p+4,name))
        fail("directory name or inode");
}
int main(int argc,char **argv)
{
    /* Only the separate ordinary login profile may append four storage
     * files; preserve every existing independent input index. */
    const unsigned storage_extra=argc==75 ? 4 : 0;
    argc-=storage_extra;
    if (argc!=4 && argc!=15 && argc!=28 && argc!=36 && argc!=39 && argc!=40 && argc!=41 && argc!=42 && argc!=43 && argc!=46 && argc!=54 && argc!=71 && argc!=74 && argc!=76) fail("expected image, mfs, marker and optional userland inputs");
    const struct item *tree=argc==28 ? login_tree : shell_tree;
    unsigned count=argc==4 ? 6 : (argc==28 ? sizeof login_tree : sizeof shell_tree)/sizeof *tree-1;
    if (argc==36 || argc==39 || argc==40 || argc==41 || argc==42 || argc==43 || argc==46 || argc==54 || argc==71 || argc==74 || argc==76) {
        tree=startup_tree;
        count=startup_tree_init(argc>=46 ? 5 : argc>=39 ? 3 : 0, argc>=71 ? 5 : argc==54 ? 4 : argc>=40 ? 1 : 0,
            argc>=41 ? 1 : 0, argc>=42 ? 1 : 0, argc>=43 ? 1 : 0, argc>=46 ? 1 : 0, argc>=54 ? 1 : 0,
            storage_extra);
    }
    if (argc==74 || argc==76) {
        const unsigned dir=count+1;
        if (count+(argc==76 ? 6 : 4)>=sizeof startup_tree/sizeof *startup_tree)
            fail("fixture inode inventory");
        const struct item directory=DIR(1,"archiveqa");
        startup_tree[++count]=directory;
        if (argc==74) {
            const struct item gzip=BIN(dir,"gzip",71), pax=BIN(dir,"pax",72),
                run=CFG(dir,"run.sh",73);
            startup_tree[++count]=gzip;
            startup_tree[++count]=pax;
            startup_tree[++count]=run;
        } else {
            const struct item mkfs=BIN(dir,"mkfs_mfs",71), cmp=BIN(dir,"cmp",72),
                run=CFG(dir,"run.sh",73), reference=CFG(dir,"reference.mfs",74),
                mmap_probe=BIN(dir,"file_mmap",75);
            startup_tree[++count]=mkfs;
            startup_tree[++count]=cmp;
            startup_tree[++count]=run;
            startup_tree[++count]=reference;
            startup_tree[++count]=mmap_probe;
        }
    }
    limit=argc==4 ? 32 : argc>=39 ? 128 : 64;
    first_zone=4+(limit+63)/64;
    FILE *f=fopen(argv[1],"rb");
    if (!f) fail("open");
    size_t len=fread(image,1,sizeof image,f);
    if (len<6*block || len%block || fgetc(f)!=EOF || ferror(f) || fclose(f))
        fail("image size");
    blocks=(unsigned)(len/block);
    const unsigned char *s=image+1024;
    if ((argc==4 && blocks!=128) || u32(s)!=limit || u16(s+6)!=1 ||
        u16(s+8)!=1 || u16(s+10)!=first_zone || u16(s+12)!=0 || u32(s+20)!=blocks ||
        u16(s+24)!=0x4d5a || u16(s+28)!=block || !bit(2,0) || !bit(3,0))
        fail("unexpected fixture superblock or reserved bits");
    for (unsigned n=1;n<=limit;n++) {
        if (bit(2,n)!=(n<=count)) fail("inode map");
        if (n>count) continue;
        const struct item *t=&tree[n];
        const unsigned char *i=inode(n);
        unsigned links=1, size=u32(i+8), slots=0;
        if (u16(i)!=t->mode || u16(i+4)!=(t->gid==1001 ? 1001 : 0) || u16(i+6)!=t->gid) fail(t->name);
        switch (t->mode&0170000) {
        case 0040000: {
            const unsigned char *p=zone(u32(i+24));
            unsigned entries=2;
            links=2;
            slots=1;
            entry(p,n,".");
            entry(p+64,t->parent,"..");
            for (unsigned j=2;j<=count;j++) if (tree[j].parent==n) {
                entry(p+64*entries++,j,tree[j].name);
                if ((tree[j].mode&0170000)==0040000) links++;
            }
            if (size!=entries*64) fail("directory size");
            break;
        }
        case 0020000:
        case 0060000:
            if (size || u32(i+24)!=t->value) fail("device identity");
            slots=1;
            break;
        case 0100000:
            if (t->value) compare_file(n,argv[t->value]);
            else if (size) fail("nonempty accounting file");
            slots=(size+block-1)/block;
            if (slots>7) slots=8;
            break;
        default: fail("type");
        }
        if (u16(i+2)!=links) fail("link count");
        for (;slots<10;slots++) if (u32(i+24+4*slots)) fail("extra zone");
    }
    unsigned freeblocks=0;
    for (unsigned n=first_zone;n<blocks;n++) {
        if (bit(3,n-(first_zone-1))!=used[n]) fail("zone map");
        if (!used[n]) freeblocks++;
    }
    /* Both validated archive input shapes retain the same scratch budget. */
    const unsigned runtime_reserve = argc==74 || argc==76 ? 24 : 16;
    if (argc!=4 && freeblocks!=runtime_reserve) fail("userland reserve");
    if (argc!=4) printf("PASS: exact qualification MFS runtime reserve %u free blocks\n", freeblocks);
    puts("PASS: actual MFS directory, direct and indirect file data match fixture inputs");
    puts("PASS: actual qualification /dev/console character device");
    return 0;
}
