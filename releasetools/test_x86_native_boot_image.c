#include "pt64_vm_boot_image.h"
#include <machine/elf.h>
#include <sys/mman.h>
#include <string.h>
#include <stdlib.h>
#include <stdio.h>

#define CHECK(e) do { if (!(e)) { return __LINE__; } } while (0)
#define NT 32u
#define NP 16u
#define TABLE_BASE UINT64_C(0x100000000)
#define PAYLOAD_BASE UINT64_C(0x200000000)
#define TEXT UINT64_C(0x300000000)
#define RODATA (TEXT+UINT64_C(0x200000))
#define DATA (TEXT+UINT64_C(0x400000))
#define STACK (TEXT+UINT64_C(0x800000))
static _Alignas(4096) uint64_t tables[NT][VM_PT64_ENTRIES];
static _Alignas(4096) unsigned char payload[NP][VM_PT64_PAGE_SIZE];
static uint64_t saved[NT][VM_PT64_ENTRIES];
static unsigned owned[NT], was_owned[NT], used[NP], writable[NP];
static unsigned allocs, reads, finishes, releases, bad, fail_read, fail_alloc;
static unsigned table_allocs, fail_table;
static pt_t pt;
static struct libexec_native_image_plan plan, failed_plan;
static struct pt64_vm_boot_page pages[NP];
static union { Elf_Ehdr alignment; unsigned char data[16384]; } file;

static uint64_t *resolve(void *arg, uint64_t phys)
{
    (void)arg;
    if (phys < TABLE_BASE || (phys-TABLE_BASE)%VM_PT64_PAGE_SIZE ||
        (phys-TABLE_BASE)/VM_PT64_PAGE_SIZE >= NT) return NULL;
    size_t i=(phys-TABLE_BASE)/VM_PT64_PAGE_SIZE;
    return owned[i] ? tables[i] : NULL;
}
static int table_alloc(void *arg, struct vm_pt64_page *page)
{
    (void)arg;
    ++table_allocs;
    if (fail_table && table_allocs == fail_table) return -1;
    for (unsigned i=1;i<NT;++i) if (!owned[i]) {
        owned[i]=1; page->phys=TABLE_BASE+(uint64_t)i*VM_PT64_PAGE_SIZE;
        page->words=tables[i]; return 0;
    }
    return -1;
}
static void table_release(void *arg, const struct vm_pt64_page *page)
{
    (void)arg;
    size_t i=(page->phys-TABLE_BASE)/VM_PT64_PAGE_SIZE;
    if (i==0 || i>=NT || !owned[i] || page->words!=tables[i]) { bad=1; return; }
    owned[i]=0;
}
static size_t index_of(phys_bytes phys)
{
    if (phys<PAYLOAD_BASE || (phys-PAYLOAD_BASE)%VM_PT64_PAGE_SIZE) return NP;
    return (phys-PAYLOAD_BASE)/VM_PT64_PAGE_SIZE;
}
static int payload_alloc(void *arg, phys_bytes *phys, unsigned char **alias)
{
    (void)arg;
    ++allocs;
    if (fail_alloc && allocs==fail_alloc) return ENOMEM;
    for (unsigned i=0;i<NP;++i) if (writable[i]) bad=1;
    for (unsigned i=0;i<NP;++i) if (!used[i]) {
        used[i]=1; writable[i]=1; *phys=PAYLOAD_BASE+(uint64_t)i*VM_PT64_PAGE_SIZE;
        *alias=payload[i]; memset(*alias,0xa5,VM_PT64_PAGE_SIZE); return OK;
    }
    return ENOMEM;
}
static void end_write(void *arg,phys_bytes phys,unsigned char *alias)
{
    (void)arg;
    size_t i=index_of(phys);
    if (i>=NP || !used[i] || !writable[i] || alias!=payload[i]) {bad=1;return;}
    writable[i]=0; ++finishes;
}
static int mapped_payload(phys_bytes phys)
{
    const uint64_t va[]={TEXT,TEXT+4096,TEXT+8192,RODATA,DATA,STACK-8192,STACK-4096};
    struct vm_pt64_mapping m;
    for(size_t i=0;i<sizeof(va)/sizeof(va[0]);++i)
        if(vm_pt64_lookup(&pt.pt_tree,va[i],&m)==VM_PT64_OK && m.phys==phys) return 1;
    return 0;
}
static void release(void *arg,phys_bytes phys)
{
    (void)arg;
    size_t i=index_of(phys);
    if(i>=NP || !used[i] || writable[i] || mapped_payload(phys)) {bad=1;return;}
    used[i]=0; ++releases;
}
static int read_image(void *arg,off_t off,unsigned char *dest,size_t bytes)
{
    (void)arg;
    ++reads;
    if(fail_read && reads==fail_read) return EIO;
    if(off<0 || (uint64_t)off>sizeof(file.data) || bytes>sizeof(file.data)-(size_t)off)
        return EINVAL;
    int found=0;
    for(unsigned i=0;i<NP;++i) if(used[i] && writable[i]) {
        /* Destination must still be a temporary alias with no target leaf. */
        if(mapped_payload(PAYLOAD_BASE+(uint64_t)i*VM_PT64_PAGE_SIZE)) bad=1;
        uintptr_t delta=(uintptr_t)dest-(uintptr_t)payload[i];
        if(delta<VM_PT64_PAGE_SIZE && bytes<=VM_PT64_PAGE_SIZE-delta) found=1;
    }
    if(!found) {bad=1;return EINVAL;}
    memcpy(dest,file.data+(size_t)off,bytes); return OK;
}
static int unchanged(void)
{
    if (bad) return 0;
    for(unsigned i=0;i<NP;++i) if(used[i] || writable[i]) return 0;
    for(unsigned i=0;i<NT;++i)
        if(owned[i]!=was_owned[i] || (owned[i] && memcmp(tables[i],saved[i],sizeof tables[i]))) return 0;
    return 1;
}
/* Actual NetBSD assertion import from libexec; host test only. */
void __assert13(const char *f,int n,const char *fn,const char *x);
void __assert13(const char *f,int n,const char *fn,const char *x)
{(void)f;(void)n;(void)fn;(void)x;abort();}
int main(void);
int main(void)
{
    const struct vm_pt64_ops tables_ops={table_alloc,resolve,table_release};
    const struct pt64_vm_boot_ops ops={payload_alloc,end_write,release,read_image};
    struct vm_pt64_page root={TABLE_BASE,tables[0]};
    owned[0]=1;
    CHECK(pt64_vm_prepare(&pt,root,48,&tables_ops,NULL)==OK);
    CHECK(vm_pt64_map(&pt.pt_tree,UINT64_C(0xffff800000001000),UINT64_C(0x700000000),VM_PT64_EXEC)==VM_PT64_OK);
    memcpy(was_owned,owned,sizeof owned); memcpy(saved,tables,sizeof tables);
    Elf_Ehdr *eh=(void *)file.data;
    Elf_Phdr *ph=(void *)(file.data+sizeof(*eh));
    memcpy(eh->e_ident,ELFMAG,SELFMAG); eh->e_ident[EI_CLASS]=ELF_TARG_CLASS;
    eh->e_ident[EI_DATA]=ELF_TARG_DATA; eh->e_ident[EI_VERSION]=EV_CURRENT;
    eh->e_machine=ELF_TARG_MACH; eh->e_type=ET_EXEC; eh->e_version=EV_CURRENT;
    eh->e_phentsize=sizeof(*ph); eh->e_phoff=sizeof(*eh); eh->e_phnum=3;
    eh->e_entry=TEXT+0x123;
    ph[0].p_type=PT_LOAD; ph[0].p_flags=PF_R|PF_X;
    ph[0].p_vaddr=TEXT+0x123; ph[0].p_offset=0x123;
    ph[0].p_filesz=5000; ph[0].p_memsz=9000; ph[0].p_align=4096;
    ph[1].p_type=PT_LOAD; ph[1].p_flags=PF_R; ph[1].p_vaddr=RODATA;
    ph[1].p_offset=8192; ph[1].p_filesz=64; ph[1].p_memsz=64; ph[1].p_align=4096;
    ph[2].p_type=PT_LOAD; ph[2].p_flags=PF_R|PF_W; ph[2].p_vaddr=DATA+7;
    ph[2].p_memsz=32; ph[2].p_align=1;
    for(size_t i=0;i<5000;++i) file.data[0x123+i]=(unsigned char)(i%251+1);
    memset(file.data+8192,0x5c,64);
    struct exec_info ex={0}; ex.hdr=(char *)file.data; ex.hdr_len=4096;
    ex.filesize=sizeof file.data; ex.stack_size=8192; ex.stack_high=STACK;
    const struct pt64_vm_boot_image sentinel={11,12,13,14,15};
    struct pt64_vm_boot_image image=sentinel;
#define SAME_IMAGE (memcmp(&image,&sentinel,sizeof image)==0)
#define LOAD(cap) pt64_vm_load_boot_image(&pt,&ex,&ops,NULL,&plan,pages,(cap),&image)
    CHECK(LOAD(6)==ENOMEM && !allocs && SAME_IMAGE && unchanged());
    ph[0].p_flags|=PF_W;
    memset(&failed_plan,0x6a,sizeof failed_plan);
    plan=failed_plan;
    CHECK(libexec_native_prepare_image(&ex,&plan)==ENOEXEC && !memcmp(&plan,&failed_plan,sizeof plan));
    CHECK(LOAD(NP)==ENOEXEC && !allocs && SAME_IMAGE && unchanged());
    ph[0].p_flags=PF_R|PF_X;
    ph[0].p_align=UINT64_C(0x200000); ex.load_offset=4096;
    CHECK(LOAD(NP)==ENOEXEC && !allocs && SAME_IMAGE && unchanged());
    ph[0].p_align=4096; ex.load_offset=0;
    ex.hdr=(char *)file.data+1;
    CHECK(LOAD(NP)==ENOEXEC && !allocs && SAME_IMAGE && unchanged());
    ex.hdr=(char *)file.data;
    CHECK(vm_pt64_map(&pt.pt_tree,DATA,UINT64_C(0x700001000),VM_PT64_USER)==VM_PT64_OK);
    CHECK(LOAD(NP)==EEXIST && !allocs && SAME_IMAGE);
    struct vm_pt64_mapping before;
    CHECK(vm_pt64_unmap(&pt.pt_tree,DATA,&before)==VM_PT64_OK && unchanged());
    fail_read=2;
    CHECK(LOAD(NP)==EIO && allocs==2 && finishes==2 && releases==2 && SAME_IMAGE && unchanged());
    allocs=reads=finishes=releases=fail_read=0; fail_alloc=4;
    CHECK(LOAD(NP)==ENOMEM && allocs==4 && finishes==3 && releases==3 && SAME_IMAGE && unchanged());
    allocs=reads=finishes=releases=fail_alloc=0; fail_table=table_allocs+4;
    CHECK(LOAD(NP)==ENOMEM && allocs>1 && finishes==allocs && releases==allocs && SAME_IMAGE && unchanged());
    allocs=reads=finishes=releases=fail_table=0;
    CHECK(LOAD(NP)==OK && !bad && image.pc==eh->e_entry && image.load_base==TEXT &&
        image.stack_low==STACK-8192 && image.stack_high==STACK && image.page_count==7 &&
        allocs==7 && finishes==7 && releases==0 && reads==3);
    for(size_t i=0;i<image.page_count;++i) {
        const struct pt64_vm_boot_page *p=&pages[i];
        size_t k=index_of(p->phys); struct vm_pt64_mapping m;
        CHECK(k<NP && used[k] && !writable[k] && vm_pt64_lookup(&pt.pt_tree,p->va,&m)==VM_PT64_OK && m.phys==p->phys);
        unsigned wanted=VM_PT64_USER;
        if(p->va<RODATA) wanted|=VM_PT64_EXEC;
        else if(p->va>=DATA) wanted|=VM_PT64_WRITE;
        CHECK(m.prot==wanted && p->prot==wanted);
        for(size_t j=0;j<VM_PT64_PAGE_SIZE;++j) {
            uint64_t address=p->va+j;
            unsigned char byte=0;
            if(address>=TEXT+0x123 && address<TEXT+0x123+5000) byte=file.data[0x123+(address-TEXT-0x123)];
            if(address>=RODATA && address<RODATA+64) byte=0x5c;
            CHECK(payload[k][j]==byte);
        }
    }
    CHECK(vm_pt64_lookup(&pt.pt_tree,UINT64_C(0xffff800000001000),&before)==VM_PT64_OK && before.phys==UINT64_C(0x700000000));
    CHECK(LOAD(NP)==EEXIST && allocs==7 && image.page_count==7);
    CHECK(pt64_vm_seal(&pt)==OK && LOAD(NP)==EBUSY && allocs==7);
    return 0;
}
