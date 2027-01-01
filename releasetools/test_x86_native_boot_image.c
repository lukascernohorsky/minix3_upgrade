#include "pt64_vm_boot_image.h"
#include "pt64_vm_arena.h"
#include "boot_module_source.h"
#include "../minix/lib/libexec/native_exec_frame.h"
#include <machine/elf.h>
#include <sys/mman.h>
#include <string.h>
#include <stdlib.h>
#include <stdio.h>
#include <lib.h>
#include <sys/exec.h>
#include <sys/exec_elf.h>

#define CHECK(e) do { if (!(e)) { return __LINE__; } } while (0)
#define NT 32u
#define NP 192u
#define TABLE_BASE UINT64_C(0x100000000)
#define PAYLOAD_BASE UINT64_C(0x200000000)
#define MODULE_BASE UINT64_C(0x900000000)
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
static unsigned module_reads, fail_module_read;
static size_t observed_header;
static _Alignas(16) char module_header[4096];
static pt_t pt;
static pt_t *active_pt = &pt;
static struct pt64_vm_arena owned_arena;
static unsigned char arena_used[NT];
static _Alignas(4096) uint64_t arena_tables[NT][VM_PT64_ENTRIES];
static _Alignas(16) char stack_frame[8192], actual_frame[8192];
static char long_arg[4501];
static unsigned user_sp_calls;
vir_bytes minix_get_user_sp(void) { ++user_sp_calls; return UINT64_C(0x700000000000); }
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
static int end_write(void *arg,phys_bytes phys,unsigned char *alias)
{
    (void)arg;
    size_t i=index_of(phys);
    if (i>=NP || !used[i] || !writable[i] || alias!=payload[i]) {bad=1;return EFAULT;}
    writable[i]=0; ++finishes; return OK;
}
static int mapped_payload(phys_bytes phys)
{
    const uint64_t va[]={TEXT,TEXT+4096,TEXT+8192,RODATA,DATA,DATA+4096,DATA+8192,STACK-8192,STACK-4096};
    struct vm_pt64_mapping m;
    for(size_t i=0;i<sizeof(va)/sizeof(va[0]);++i)
        if(vm_pt64_lookup(&active_pt->pt_tree,va[i],&m)==VM_PT64_OK && m.phys==phys) return 1;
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
static int read_module(void *arg, phys_bytes source, unsigned char *dest,
    size_t bytes)
{
    ++module_reads;
    if (fail_module_read && module_reads == fail_module_read) return EIO;
    if(source < MODULE_BASE || source-MODULE_BASE > sizeof(file.data) ||
        bytes > sizeof(file.data)-(size_t)(source-MODULE_BASE)) return EINVAL;
    if (dest == (unsigned char *)module_header) {
        if (source != MODULE_BASE || bytes > sizeof module_header) return EINVAL;
        observed_header = bytes;
        memcpy(dest,file.data,bytes);
        return OK;
    }
    return read_image(arg,(off_t)(source-MODULE_BASE),dest,bytes);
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
    struct exec_info ex = { .hdr = NULL }; ex.hdr=(char *)file.data; ex.hdr_len=4096;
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
    /* Detach the successful legacy zero-stack image; test actual
     * native startup bytes in a fresh inactive tree. */
    for (size_t i=image.page_count;i;--i) {
        CHECK(vm_pt64_unmap(&pt.pt_tree,pages[i-1].va,&before)==VM_PT64_OK);
        release(NULL,pages[i-1].phys);
    }
    CHECK(unchanged());
    allocs=reads=finishes=releases=0;
    memset(long_arg,'q',sizeof long_arg-1);
    char *argv[]={"vm",long_arg,"boot",NULL};
    char *envp[]={"MODE=boot",NULL};
    const struct pt64_vm_boot_service service_sentinel={ {1,2,3,4,5},6,7 };
    struct pt64_vm_boot_service service=service_sentinel;
#define SAME_SERVICE (memcmp(&service,&service_sentinel,sizeof service)==0)
#define SERVICE(cap) pt64_vm_load_boot_service(&pt,&ex,&ops,NULL,&plan,pages,NP,argv,envp,stack_frame,(cap),&service)
    CHECK(SERVICE(4096)==E2BIG && !allocs && SAME_SERVICE && unchanged());
    CHECK(pt64_vm_load_boot_service(&pt,&ex,&ops,NULL,&plan,pages,NP,argv,envp,stack_frame+1,sizeof stack_frame-1,&service)==EINVAL && !allocs && SAME_SERVICE && unchanged());
    fail_alloc=7;
    CHECK(SERVICE(sizeof stack_frame)==ENOMEM && allocs==7 && finishes==6 && releases==6 && SAME_SERVICE && unchanged());
    allocs=reads=finishes=releases=fail_alloc=0;
    CHECK(SERVICE(sizeof stack_frame)==OK && !bad && !user_sp_calls &&
        service.image.pc==eh->e_entry && service.image.page_count==7 &&
        service.sp>STACK-8192 && service.sp<STACK-4096 && !(service.sp&15) &&
        service.ps_strings>=service.sp && service.ps_strings+sizeof(struct ps_strings)<=STACK &&
        allocs==7 && finishes==7 && reads==3);
    for (size_t i=0;i<service.image.page_count;++i) {
        const struct pt64_vm_boot_page *p=&pages[i];
        if(p->va<STACK-8192 || p->va>=STACK) continue;
        CHECK(p->prot==(VM_PT64_USER|VM_PT64_WRITE));
        memcpy(actual_frame+(p->va-(STACK-8192)),payload[index_of(p->phys)],4096);
    }
    const size_t start=service.sp-(STACK-8192);
    const size_t frame_size=STACK-service.sp;
    for (size_t i=0;i<start;++i) CHECK(actual_frame[i]==0);
    CHECK(!memcmp(actual_frame+start,stack_frame,frame_size));
    const uintptr_t *words=(const void *)(actual_frame+start);
    CHECK(words[0]==3 && !words[4] && !words[6]);
    const size_t strings_begin=7*sizeof(uintptr_t)+PMEF_AUXVECTORS*sizeof(AuxInfo)+PMEF_EXECNAMELEN1;
    for (size_t i=7*sizeof(uintptr_t);i<strings_begin;++i) CHECK(actual_frame[start+i]==0);
    for (size_t i=0;i<3;++i) {
        CHECK(words[i+1]>=service.sp+strings_begin && words[i+1]<STACK);
        CHECK(!strcmp(actual_frame+(words[i+1]-(STACK-8192)),argv[i]));
    }
    CHECK(words[5]>=service.sp+strings_begin && words[5]<STACK && !strcmp(actual_frame+(words[5]-(STACK-8192)),envp[0]));
    const struct ps_strings *ps=(const void *)(actual_frame+(service.ps_strings-(STACK-8192)));
    CHECK((uintptr_t)ps->ps_argvstr==service.sp+8 && ps->ps_nargvstr==3 &&
        (uintptr_t)ps->ps_envstr==service.sp+40 && ps->ps_nenvstr==1);
    for (size_t i=service.image.page_count;i;--i) {
        CHECK(vm_pt64_unmap(&pt.pt_tree,pages[i-1].va,&before)==VM_PT64_OK);
        release(NULL,pages[i-1].phys);
    }
    CHECK(unchanged());
    allocs=reads=finishes=releases=0;
    /* Use the actual libc-generated frame, not invented argv bytes. The
     * candidate stack must survive unchanged in a new inactive ELF root. */
    /* Inert interpreter argument layout only: no script execution,
     * VFS admission, credential transition or process start. */
    {
        static _Alignas(16) char input[8192], output[8192], saved_input[8192];
        char *script[]={"ordinary.sh","first argument","",NULL};
        char *environment[]={"MODE=boot","EXAMPLE=one two",NULL};
        minix_stack_ptr_t in_sp,out_sp;
        vir_bytes in_ps,out_ps;
        size_t in_size,out_size;
        CHECK(minix_stack_build_at(script,environment,STACK-8192,STACK,
            input,sizeof input,&in_sp,&in_size,&in_ps)==OK);
        CHECK(libexec_native_validate_frame(input,in_size,in_ps,
            STACK-8192,STACK)==OK);
        CHECK(libexec_native_validate_frame(input,in_size,in_ps,
            STACK,STACK-8192)==EINVAL);
        memcpy(saved_input,input,in_size);
        vir_bytes arguments[7];
        memcpy(arguments,input,sizeof arguments);
        CHECK(arguments[0]==3 && arguments[4]==0);
        char *interp[]={"/bin/sh","/home/bootqa/ordinary.sh",
            input+(arguments[2]-in_sp),input+(arguments[3]-in_sp),NULL};
        char *env[]={input+(arguments[5]-in_sp),
            input+(arguments[6]-in_sp),NULL};
        out_sp=1; out_size=2; out_ps=3;
        memset(output,0x5a,sizeof output);
        CHECK(minix_stack_build_at(interp,env,STACK-8192,STACK,
            output,16,&out_sp,&out_size,&out_ps)==-E2BIG);
        CHECK(out_sp==1 && out_size==2 && out_ps==3);
        for (size_t i=0;i<sizeof output;++i) CHECK(output[i]==0x5a);
        CHECK(minix_stack_build_at(interp,env,STACK-8192,STACK,
            output,sizeof output,&out_sp,&out_size,&out_ps)==OK);
        CHECK(libexec_native_validate_frame(output,out_size,out_ps,
            STACK-8192,STACK)==OK && !memcmp(input,saved_input,in_size));
        vir_bytes decoded[9];
        memcpy(decoded,output,sizeof decoded);
        CHECK(decoded[0]==4 && !decoded[5] && !decoded[8]);
        const char *expected[]={"/bin/sh","/home/bootqa/ordinary.sh",
            "first argument","", "MODE=boot","EXAMPLE=one two"};
        for (size_t i=0;i<6;i++) {
            size_t word=i<4 ? i+1 : i+2;
            CHECK(!strcmp(output+(decoded[word]-out_sp),expected[i]));
        }
        struct ps_strings reserialized;
        memcpy(&reserialized,output+(out_ps-out_sp),sizeof reserialized);
        CHECK(reserialized.ps_nargvstr==4 && reserialized.ps_nenvstr==2);
    }
    const vir_bytes exec_ps=service.ps_strings;
    service=service_sentinel;
#define EXEC_FRAME() pt64_vm_load_exec_image(&pt,&ex,&ops,NULL,&plan,pages,NP,stack_frame,frame_size,exec_ps,&service)
    uintptr_t *raw_words=(void *)stack_frame;
    uintptr_t saved_word=raw_words[0]; raw_words[0]=UINTPTR_MAX;
    CHECK(EXEC_FRAME()==EINVAL && !allocs && SAME_SERVICE && unchanged());
    raw_words[0]=saved_word;
    saved_word=raw_words[1]; raw_words[1]=STACK;
    CHECK(EXEC_FRAME()==EINVAL && !allocs && SAME_SERVICE && unchanged());
    raw_words[1]=saved_word;
    raw_words[4]=service_sentinel.sp;
    CHECK(EXEC_FRAME()==EINVAL && !allocs && SAME_SERVICE && unchanged());
    raw_words[4]=0;
    stack_frame[7*sizeof(uintptr_t)]=1;
    CHECK(EXEC_FRAME()==EINVAL && !allocs && SAME_SERVICE && unchanged());
    stack_frame[7*sizeof(uintptr_t)]=0;
    CHECK(pt64_vm_load_exec_image(&pt,&ex,&ops,NULL,&plan,pages,NP,stack_frame,frame_size,STACK,&service)==EINVAL &&
        !allocs && SAME_SERVICE && unchanged());
    fail_alloc=7;
    CHECK(EXEC_FRAME()==ENOMEM && allocs==7 && finishes==6 && releases==6 &&
        SAME_SERVICE && unchanged());
    allocs=reads=finishes=releases=fail_alloc=0;
    CHECK(EXEC_FRAME()==OK && service.ps_strings==exec_ps &&
        service.sp==STACK-frame_size && service.image.pc==eh->e_entry &&
        service.image.page_count==7 && !bad);
    for (size_t i=0;i<service.image.page_count;++i) {
        const struct pt64_vm_boot_page *p=&pages[i];
        if(p->va<STACK-8192 || p->va>=STACK) continue;
        CHECK(p->prot==(VM_PT64_USER|VM_PT64_WRITE));
        memcpy(actual_frame+(p->va-(STACK-8192)),payload[index_of(p->phys)],4096);
    }
    CHECK(!memcmp(actual_frame+start,stack_frame,frame_size));
    for (size_t i=service.image.page_count;i;--i) {
        CHECK(vm_pt64_unmap(&pt.pt_tree,pages[i-1].va,&before)==VM_PT64_OK);
        release(NULL,pages[i-1].phys);
    }
    CHECK(unchanged());
    allocs=reads=finishes=releases=0;
    struct pt64_vm_boot_heap exec_heap={1,2};
    service=service_sentinel;
#define EXEC_HEAP(cap) pt64_vm_load_exec_image_heap(&pt,&ex,&ops,NULL,&plan,pages,(cap),stack_frame,frame_size,exec_ps,&service,8192,&exec_heap)
    CHECK(EXEC_HEAP(8)==ENOMEM && !allocs && SAME_SERVICE && unchanged() &&
        exec_heap.floor==1 && exec_heap.limit==2);
    CHECK(EXEC_HEAP(NP)==OK && service.image.page_count==9 &&
        exec_heap.floor==DATA+39 && exec_heap.limit==DATA+3*4096 &&
        service.ps_strings==exec_ps && service.sp==STACK-frame_size);
    for (size_t i=service.image.page_count;i;--i) {
        CHECK(vm_pt64_unmap(&pt.pt_tree,pages[i-1].va,&before)==VM_PT64_OK);
        release(NULL,pages[i-1].phys);
    }
    CHECK(unchanged());
    allocs=reads=finishes=releases=0;
    /* The ordinary copied frame is unchanged when the initial user stack
     * is larger. Check every mapped page and the guard just below it. */
    ex.stack_size=PT64_NATIVE_EXEC_STACK_BYTES;
    service=service_sentinel;
    exec_heap=(struct pt64_vm_boot_heap){1,2};
    const size_t stack_pages=PT64_NATIVE_EXEC_STACK_BYTES/VM_PT64_PAGE_SIZE;
    const size_t expected_pages=7+stack_pages;
    CHECK(EXEC_HEAP(expected_pages-1)==ENOMEM && !allocs &&
        SAME_SERVICE && unchanged() && exec_heap.floor==1 && exec_heap.limit==2);
    fail_alloc=(unsigned)expected_pages;
    CHECK(EXEC_HEAP(NP)==ENOMEM && allocs==expected_pages &&
        finishes==expected_pages-1 && releases==expected_pages-1 &&
        SAME_SERVICE && unchanged());
    allocs=reads=finishes=releases=fail_alloc=0;
    CHECK(EXEC_HEAP(NP)==OK && service.image.page_count==expected_pages &&
        service.image.stack_low==STACK-PT64_NATIVE_EXEC_STACK_BYTES &&
        service.image.stack_high==STACK && service.sp==STACK-frame_size &&
        service.ps_strings==exec_ps);
    struct vm_pt64_mapping guard;
    CHECK(vm_pt64_lookup(&pt.pt_tree,service.image.stack_low-VM_PT64_PAGE_SIZE,
        &guard)!=VM_PT64_OK);
    size_t seen_stack=0;
    for (size_t i=0;i<service.image.page_count;++i) {
        const struct pt64_vm_boot_page *p=&pages[i];
        if (p->va<service.image.stack_low || p->va>=STACK) continue;
        const size_t k=index_of(p->phys);
        CHECK(k<NP && p->prot==(VM_PT64_USER|VM_PT64_WRITE) && !writable[k]);
        for (size_t j=0;j<VM_PT64_PAGE_SIZE;++j) {
            const vir_bytes va=p->va+j;
            const unsigned char expected=va<service.sp ? 0 :
                (unsigned char)stack_frame[va-service.sp];
            CHECK(payload[k][j]==expected);
        }
        ++seen_stack;
    }
    CHECK(seen_stack==stack_pages);
    for (size_t i=service.image.page_count;i;--i) {
        CHECK(vm_pt64_unmap(&pt.pt_tree,pages[i-1].va,&before)==VM_PT64_OK);
        release(NULL,pages[i-1].phys);
    }
    CHECK(unchanged());
    allocs=reads=finishes=releases=0;
    /* Exercise the actual ordinary exec heap capacity, without executing
     * an image or altering grant, root or privilege admission. */
    const size_t heap_pages=PT64_NATIVE_EXEC_HEAP_BYTES/VM_PT64_PAGE_SIZE;
    const size_t full_pages=5+stack_pages+heap_pages;
    service=service_sentinel;
    exec_heap=(struct pt64_vm_boot_heap){1,2};
#define EXEC_FULL_HEAP(cap) pt64_vm_load_exec_image_heap(&pt,&ex,&ops,NULL,&plan,pages,(cap),stack_frame,frame_size,exec_ps,&service,PT64_NATIVE_EXEC_HEAP_BYTES,&exec_heap)
    CHECK(full_pages<=NP && EXEC_FULL_HEAP(full_pages-1)==ENOMEM &&
        !allocs && SAME_SERVICE && unchanged() && exec_heap.floor==1 && exec_heap.limit==2);
    fail_alloc=(unsigned)full_pages;
    CHECK(EXEC_FULL_HEAP(NP)==ENOMEM && allocs==full_pages &&
        finishes==full_pages-1 && releases==full_pages-1 &&
        SAME_SERVICE && unchanged() && exec_heap.floor==1 && exec_heap.limit==2);
    allocs=reads=finishes=releases=fail_alloc=0;
    CHECK(EXEC_FULL_HEAP(NP)==OK && service.image.page_count==full_pages &&
        exec_heap.floor==DATA+39 && exec_heap.limit==DATA+VM_PT64_PAGE_SIZE+PT64_NATIVE_EXEC_HEAP_BYTES &&
        service.sp==STACK-frame_size && service.ps_strings==exec_ps);
    CHECK(vm_pt64_lookup(&pt.pt_tree,exec_heap.limit,&guard)!=VM_PT64_OK &&
        vm_pt64_lookup(&pt.pt_tree,service.image.stack_low-VM_PT64_PAGE_SIZE,&guard)!=VM_PT64_OK);
    size_t seen_heap=0;
    for (size_t i=0;i<service.image.page_count;++i) {
        const struct pt64_vm_boot_page *p=&pages[i];
        if(p->va<DATA+VM_PT64_PAGE_SIZE || p->va>=exec_heap.limit) continue;
        const size_t k=index_of(p->phys);
        CHECK(k<NP && p->prot==(VM_PT64_USER|VM_PT64_WRITE) && !writable[k]);
        for (size_t j=0;j<VM_PT64_PAGE_SIZE;++j) CHECK(payload[k][j]==0);
        ++seen_heap;
    }
    CHECK(seen_heap==heap_pages);
    for (size_t i=service.image.page_count;i;--i) {
        CHECK(vm_pt64_unmap(&pt.pt_tree,pages[i-1].va,&before)==VM_PT64_OK);
        release(NULL,pages[i-1].phys);
    }
    CHECK(unchanged());
    ex.stack_size=8192;
    allocs=reads=finishes=releases=0;
    const struct pt64_vm_boot_module_ops module_ops={payload_alloc,end_write,release,read_module};
    struct boot_image module = { .proc_nr = 0 };
    strcpy(module.proc_name,"rs"); module.start_addr=MODULE_BASE;
    module.len=sizeof file.data;
    service=service_sentinel;
#define MODULE_LOAD() pt64_vm_load_boot_module(&pt,&module,STACK,8192,&module_ops,NULL, \
    module_header,sizeof module_header,&plan,pages,NP,stack_frame,sizeof stack_frame,&service)
    module.len=sizeof(Elf_Ehdr)-1;
    CHECK(MODULE_LOAD()==ENOEXEC && observed_header==module.len &&
        module_reads==1 && !allocs && SAME_SERVICE && unchanged());
    module.len=sizeof file.data;
    module_reads=0; observed_header=0;
    module.start_addr=UINT64_MAX-8;
    CHECK(MODULE_LOAD()==EINVAL && !module_reads && SAME_SERVICE && unchanged());
    module.start_addr=MODULE_BASE;
    module.proc_name[0]=0;
    CHECK(MODULE_LOAD()==EINVAL && !module_reads && SAME_SERVICE && unchanged());
    memset(module.proc_name,'x',sizeof module.proc_name);
    CHECK(MODULE_LOAD()==EINVAL && !module_reads && SAME_SERVICE && unchanged());
    strcpy(module.proc_name,"rs");
    fail_module_read=1;
    CHECK(MODULE_LOAD()==EIO && module_reads==1 && !allocs && SAME_SERVICE && unchanged());
    module_reads=0; fail_module_read=3;
    CHECK(MODULE_LOAD()==EIO && module_reads==3 && allocs==2 && finishes==2 &&
        releases==2 && SAME_SERVICE && unchanged());
    allocs=reads=finishes=releases=module_reads=fail_module_read=0;
    CHECK(MODULE_LOAD()==OK && !bad && observed_header==sizeof module_header &&
        module_reads==4 && reads==3 && allocs==7 && finishes==7 &&
        service.image.pc==eh->e_entry && service.image.page_count==7);
    for (size_t i=0;i<service.image.page_count;++i) {
        const struct pt64_vm_boot_page *p=&pages[i];
        if(p->va<STACK-8192 || p->va>=STACK) continue;
        CHECK(p->prot==(VM_PT64_USER|VM_PT64_WRITE));
        memcpy(actual_frame+(p->va-(STACK-8192)),payload[index_of(p->phys)],4096);
    }
    const uintptr_t *module_words=(const void *)(actual_frame+(service.sp-(STACK-8192)));
    CHECK(module_words[0]==1 && !module_words[2] && !module_words[3] &&
        module_words[1]>=service.sp && module_words[1]<STACK &&
        !strcmp(actual_frame+(module_words[1]-(STACK-8192)),"rs"));
    /* Repeat real boot-module construction with the production owned
     * root. First detach each fixture payload and the supervisor mapping. */
    for (size_t i=service.image.page_count;i;--i) {
        CHECK(vm_pt64_unmap(&pt.pt_tree,pages[i-1].va,&before)==VM_PT64_OK);
        release(NULL,pages[i-1].phys);
    }
    CHECK(unchanged());
    allocs=reads=finishes=releases=module_reads=0;
    struct pt64_vm_boot_heap heap={1,2};
    service=service_sentinel;
#define HEAP_LOAD(n, cap) pt64_vm_load_boot_module_heap(&pt,&module,STACK,8192,&module_ops,NULL, \
    module_header,sizeof module_header,&plan,pages,(cap),stack_frame,sizeof stack_frame,&service,(n),&heap)
    CHECK(HEAP_LOAD(8192,8)==ENOMEM && heap.floor==1 && heap.limit==2 &&
        SAME_SERVICE && !allocs && unchanged());
    CHECK(HEAP_LOAD(1,NP)==EINVAL && heap.floor==1 && heap.limit==2 &&
        SAME_SERVICE && !allocs && unchanged());
    fail_alloc=7;
    CHECK(HEAP_LOAD(8192,NP)==ENOMEM && heap.floor==1 && heap.limit==2 &&
        SAME_SERVICE && allocs==7 && releases==6 && unchanged());
    allocs=reads=finishes=releases=module_reads=fail_alloc=0;
    CHECK(HEAP_LOAD(8192,NP)==OK && heap.floor==DATA+39 &&
        heap.limit==DATA+3*4096 && service.image.page_count==9);
    for (vir_bytes va=DATA+4096;va<heap.limit;va+=4096) {
        struct vm_pt64_mapping m;
        CHECK(vm_pt64_lookup(&pt.pt_tree,va,&m)==VM_PT64_OK &&
            m.prot==(VM_PT64_USER|VM_PT64_WRITE));
        size_t k=index_of(m.phys);
        CHECK(k<NP && !writable[k]);
        for (size_t j=0;j<4096;++j) CHECK(payload[k][j]==0);
    }
    CHECK(vm_pt64_lookup(&pt.pt_tree,heap.limit,&before)==VM_PT64_MISSING);
    for (size_t i=service.image.page_count;i;--i) {
        CHECK(vm_pt64_unmap(&pt.pt_tree,pages[i-1].va,&before)==VM_PT64_OK);
        release(NULL,pages[i-1].phys);
    }
    CHECK(unchanged());
    CHECK(vm_pt64_unmap(&pt.pt_tree,UINT64_C(0xffff800000001000),
        &before)==VM_PT64_OK && !bad);
    CHECK(pt64_vm_arena_create(&owned_arena,TABLE_BASE+UINT64_C(0x100000),48,arena_tables[0],NT,
        arena_used,NT)==OK);
    active_pt=&owned_arena.pt;
    allocs=reads=finishes=releases=module_reads=0;
    CHECK(pt64_vm_load_boot_module(active_pt,&module,STACK,8192,&module_ops,NULL,
        module_header,sizeof module_header,&plan,pages,NP,stack_frame,sizeof stack_frame,
        &service)==OK && !bad && allocs==7 && owned_arena.count>1);
    for (size_t i=service.image.page_count;i;--i) {
        CHECK(vm_pt64_unmap(&active_pt->pt_tree,pages[i-1].va,&before)==VM_PT64_OK);
        release(NULL,pages[i-1].phys);
    }
    CHECK(!bad && owned_arena.count==1 && releases==7);
    CHECK(pt64_vm_arena_destroy_empty(&owned_arena)==OK);
    active_pt=&pt;
    CHECK(pt64_vm_seal(&pt)==OK && MODULE_LOAD()==EBUSY && allocs==7);
    CHECK(LOAD(NP)==EBUSY && SERVICE(sizeof stack_frame)==EBUSY);
    return 0;
}
