#!/bin/sh
# Execute the actual internal exec retirement functions with inert tables.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
cat > "$tmp/test.c" <<'C'
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <setjmp.h>
#include "native_root_pool.h"
#include "native_frame_roles.h"
#define PAGE 4096
#define LIMIT (64*PAGE)
#define SERVICE_TABLES 2
#define NR_BOOT_MODULES 2
#define NR_PROCS 4
#define PT64_BOOT_BIND_PAGES 8
#define AMD64_ROOT_USER 4
#define MINIX_AMD64_USER_ANON_BASE UINT64_C(0x52000000)
#define MINIX_AMD64_USER_ANON_END UINT64_C(0x53000000)
#define PM_PROC_NR 0
#define VM_PROC_NR 1
#define USER_PRIV_ID 0
#define RTS_PROC_STOP 16
#define EPERM (-1)
#define _ENDPOINT_P(e) ((e)==19?2:-1)
#define NONE (-1)
#define OK 0
#define EFAULT (-14)
#define EBUSY (-16)
#define EINVAL (-22)
#define ENOMEM (-12)
#define RTS_BOOTINHIBIT 1
#define RTS_VMINHIBIT 2
#define RTS_RECEIVING 4
#define RTS_SENDING 8
#define SYS_PROC 1
typedef uint64_t phys_bytes;
typedef uint64_t vir_bytes;
typedef int endpoint_t;
struct amd64_kernel_user_leaf { uint64_t va,phys; unsigned prot; };
struct pt64_vm_boot_page {uint64_t va,phys;unsigned prot;};
struct amd64_kernel_root { uint64_t base,*words; size_t pages; unsigned physical_bits; };
struct arena { uint64_t base,*words; };
struct proc {
    int p_nr,p_endpoint,p_rts_flags,p_getfrom_e,empty;
    struct { unsigned s_flags; } priv;
    struct { uint64_t p_cr3,*p_cr3_v; size_t p_cr3_pages; unsigned p_cr3_phys_bits; } p_seg;
    struct { uint64_t pc,sp,bx; } p_reg;
};
struct service_root { struct arena arena; struct proc *owner; int endpoint,retired,exec_image,fork_image; size_t private_offset; };
static struct service_root services[NR_PROCS],exec_replacements[NR_PROCS];
static struct proc procs[NR_PROCS],*proc_ptr,*ptproc;
static struct proc *initial_vm=&procs[VM_PROC_NR];
#define isemptyp(p) ((p)->empty)
#define priv_addr(i) (&procs[2].priv)
#define proc_ptr_ok(p) ((p)==&procs[2])
static struct { int endpoint,pending; vir_bytes pc,sp,ps; struct service_root *prior; size_t previous_count; uint64_t transaction; struct pt64_vm_boot_page previous[PT64_BOOT_BIND_PAGES]; unsigned char previous_role[PT64_BOOT_BIND_PAGES]; } exec_start;
static unsigned char self_frames[LIMIT/PAGE/8],cache_frames[LIMIT/PAGE/8];
static uint16_t cache_readers[LIMIT/PAGE];
static struct amd64_native_frame_roles frame_roles={self_frames,cache_frames,LIMIT/PAGE,cache_readers};
static size_t offsets[4];
static struct amd64_native_root_pool released_roots={offsets,0,4};
static uint64_t tables[16*PAGE/sizeof(uint64_t)];
static struct { unsigned char seen[8]; } workspace;
struct amd64_boot_vm {
    size_t base,alias,table_pages,next_payload,payload_pages;
    struct { unsigned physical_bits; } current;
    struct { uint64_t user_va,phys; } public_page;
    typeof(workspace) *work;
};
static struct amd64_boot_vm boot,*configured=&boot;
static struct amd64_kernel_user_leaf fixture[3];
static size_t fixture_count;
static int snapshot_ok=1,kernel_active=1;
static jmp_buf panic_env;
#define panic(...) longjmp(panic_env,1)
#define priv(p) (&(p)->priv)
#define get_cpulocal_var(x) (x)
#define RTS_ISSET(p,f) (((p)->p_rts_flags&(f))==(f))
#define RTS_UNSET(p,f) ((p)->p_rts_flags&=~(f))
static struct proc *proc_addr(int i) {return &procs[i];}
static int amd64_boot_kernel_active(void) {return kernel_active;}
static int amd64_kernel_snapshot_user(const struct amd64_kernel_root *r,
    unsigned char *seen,size_t bytes,struct amd64_kernel_user_leaf *leaves,
    size_t cap,size_t *count)
{
    assert(r->words&&r->pages==SERVICE_TABLES&&seen&&bytes&&cap>=fixture_count);
    if (!snapshot_ok) return EFAULT;
    memcpy(leaves,fixture,fixture_count*sizeof(*leaves));
    *count=fixture_count;
    return OK;
}
C
extract() {
    awk -v fn="$1" -v ret="$2" '$0 ~ "^"fn"\\(" {p=1;print ret} p{print} p&&/^}/{found=1;exit} END{if(!found)exit 1}' "$root/minix/kernel/arch/x86_64/boot_vm.c" >> "$tmp/test.c"
}
sed -n '/^enum pt64_exec_previous_role {/,/^};/p; /^struct pt64_exec_retirement_receipt_request {/,/^};/p; /^struct pt64_exit_retirement_request {/,/^};/p' "$root/minix/servers/vm/arch/x86_64/pt64_vm_boot_image.h" >> "$tmp/test.c"
sed -n '/^static struct native_exit_receipt {/,/^} exit_receipts\[NR_PROCS\];/p; /^static struct native_exec_receipt {/,/^} exec_receipts\[NR_PROCS\];/p; /^enum native_retire_role {/,/^};/p' "$root/minix/kernel/arch/x86_64/boot_vm.c" >> "$tmp/test.c"
awk '/^#define NATIVE_EXIT_JOURNAL_PAGES/{p=1} /^\/\* Per-generation completion/{p=0} p{print}' "$root/minix/kernel/arch/x86_64/boot_vm.c" >> "$tmp/test.c"
sed -n '/^static int private_root_retirement_counts(/,/^}/p; /^static int native_exit_journal_reserve(/,/^}/p; /^static int native_exit_journal_matches(/,/^}/p; /^static void native_exit_journal_release(/,/^}/p' "$root/minix/kernel/arch/x86_64/boot_vm.c" >> "$tmp/test.c"
extract private_root_offset_valid 'static int'
extract service_slot 'static struct service_root *'
extract private_root_retire_preflight 'static int'
extract private_root_inventory_matches 'static int'
extract private_root_retire 'static void'
extract amd64_boot_exec_ready 'int'
extract amd64_boot_exec_finish 'void'
extract service_matches 'static int'
extract amd64_boot_exec_receipt 'int'
extract amd64_boot_exit_receipt 'int'
extract release_address_space 'int'
cat >> "$tmp/test.c" <<'C'
static void mark(uint64_t pa) {self_frames[pa/PAGE/8]|=1u<<((pa/PAGE)%8);}
static int marked(uint64_t pa) {return !!(self_frames[pa/PAGE/8]&(1u<<((pa/PAGE)%8)));}
static struct service_root *setup(int reverse)
{
    memset(services,0,sizeof(services));memset(exec_replacements,0,sizeof(exec_replacements));
    memset(procs,0,sizeof(procs));memset(self_frames,0,sizeof(self_frames));
    memset(exec_receipts,0,sizeof(exec_receipts));memset(exit_receipts,0,sizeof(exit_receipts));
    memset(exit_journal_owner,0,sizeof(exit_journal_owner));memset(exit_journal,0,sizeof(exit_journal));memset(exit_journal_role,0,sizeof(exit_journal_role));
    memset(cache_frames,0,sizeof(cache_frames));memset(cache_readers,0,sizeof(cache_readers));
    memset(tables,0xa5,sizeof(tables));memset(offsets,0,sizeof(offsets));released_roots.count=0;
    boot=(struct amd64_boot_vm){.base=16*PAGE,.alias=(uintptr_t)tables,
        .table_pages=2,.next_payload=12,.payload_pages=14,.current={32},
        .public_page={0x800000,2*PAGE},.work=&workspace};
    struct proc *p=&procs[2];
    *p=(struct proc){.p_nr=2,.p_endpoint=19,.p_rts_flags=RTS_BOOTINHIBIT|RTS_VMINHIBIT,
        .p_getfrom_e=PM_PROC_NR,.p_reg={0x400000,0x600000,0x600100}};
    proc_ptr=&procs[PM_PROC_NR];ptproc=NULL;kernel_active=1;snapshot_ok=1;
    struct service_root *prior=reverse?&exec_replacements[2]:&services[2];
    struct service_root *live=reverse?&services[2]:&exec_replacements[2];
    *prior=(struct service_root){.arena={boot.base+2*PAGE,tables+2*PAGE/sizeof(uint64_t)},
        .endpoint=NONE,.retired=1,.exec_image=1,.private_offset=2*PAGE};
    *live=(struct service_root){.arena={boot.base+4*PAGE,tables+4*PAGE/sizeof(uint64_t)},
        .endpoint=p->p_endpoint,.owner=p,.exec_image=1,.private_offset=4*PAGE};
    p->p_seg.p_cr3=live->arena.base;
    p->p_seg.p_cr3_v=live->arena.words;p->p_seg.p_cr3_pages=SERVICE_TABLES;
    p->p_seg.p_cr3_phys_bits=boot.current.physical_bits;
    exec_start.endpoint=p->p_endpoint;exec_start.pc=p->p_reg.pc;
    exec_start.sp=p->p_reg.sp;exec_start.ps=p->p_reg.bx;exec_start.pending=1;exec_start.prior=prior;
    fixture[0]=(struct amd64_kernel_user_leaf){0x400000,10*PAGE,AMD64_ROOT_USER};
    fixture[1]=(struct amd64_kernel_user_leaf){0x401000,11*PAGE,AMD64_ROOT_USER};
    fixture[2]=(struct amd64_kernel_user_leaf){boot.public_page.user_va,boot.public_page.phys,AMD64_ROOT_USER};
    fixture_count=3;exec_start.previous_count=2;
    for(size_t i=0;i<2;++i)exec_start.previous[i]=(struct pt64_vm_boot_page){fixture[i].va,fixture[i].phys,fixture[i].prot};
    mark(10*PAGE);mark(11*PAGE);mark(12*PAGE);
    struct amd64_kernel_user_leaf observed[PT64_BOOT_BIND_PAGES+1];size_t n=0;
    assert(private_root_retire_preflight(prior,observed,exec_start.previous_role,&n)==OK&&n==2);
    assert(exec_start.previous_role[0]==NATIVE_RETIRE_OWNED &&
        exec_start.previous_role[1]==NATIVE_RETIRE_OWNED);
    exec_start.transaction=1;
    exec_receipts[2]=(struct native_exec_receipt){
        .identity={.transaction=1,.old_root=prior->arena.base,
            .new_root=live->arena.base,.resident_count=n,.owned_count=n},
        .endpoint=p->p_endpoint
    };
    return prior;
}
int main(void)
{
    for(int reverse=0;reverse<2;++reverse) {
        struct service_root *prior=setup(reverse);struct proc *p=&procs[2];
        struct service_root *live=service_slot(p);
        struct amd64_kernel_user_leaf leaves[PT64_BOOT_BIND_PAGES+1];size_t n=0;
        unsigned char roles[PT64_BOOT_BIND_PAGES];
        assert(private_root_retire_preflight(prior,leaves,roles,&n)==OK&&n==2);
        assert(private_root_inventory_matches(leaves,n,exec_start.previous,2));
        assert(!memcmp(roles,exec_start.previous_role,n));
        assert(!private_root_inventory_matches(leaves,n,exec_start.previous,1));
        exec_start.previous[1].phys++;
        assert(!private_root_inventory_matches(leaves,n,exec_start.previous,2));
        exec_start.previous[1].phys--;
        p->p_rts_flags|=RTS_RECEIVING;
        assert(amd64_boot_exec_ready(p,p->p_reg.pc,p->p_reg.sp,p->p_reg.bx));
        assert(!amd64_boot_exec_ready(p,p->p_reg.pc+1,p->p_reg.sp,p->p_reg.bx));
        p->p_rts_flags&=~RTS_RECEIVING;
        /* Failure before valid final frame must not touch the predecessor. */
        ++p->p_reg.pc;
        if(!setjmp(panic_env)){amd64_boot_exec_finish(p);assert(0);}
        assert(prior->retired&&marked(10*PAGE)&&marked(11*PAGE)&&released_roots.count==0);
        --p->p_reg.pc;
        ++exec_start.previous[0].va;
        if(!setjmp(panic_env)){amd64_boot_exec_finish(p);assert(0);}
        assert(prior->retired&&marked(10*PAGE)&&released_roots.count==0);
        --exec_start.previous[0].va;
        amd64_boot_exec_finish(p);
        assert(!exec_start.pending&&!prior->private_offset&&!prior->retired);
        assert(!marked(10*PAGE)&&!marked(11*PAGE)&&marked(12*PAGE));
        assert(!marked(boot.public_page.phys)&&released_roots.count==1&&offsets[0]==2*PAGE);
        assert(p->p_seg.p_cr3==live->arena.base&&service_slot(p)==live&&!p->p_rts_flags);
        for(size_t i=2*PAGE/sizeof(uint64_t);i<4*PAGE/sizeof(uint64_t);++i)assert(tables[i]==0);
        assert(tables[4*PAGE/sizeof(uint64_t)]!=0);
        assert(exec_receipts[2].completed&&!exec_receipts[2].checked);
        struct pt64_exec_retirement_receipt_request receipt=exec_receipts[2].identity;
        proc_ptr=initial_vm;
        assert(amd64_boot_exec_receipt(p->p_endpoint,&receipt)==OK);
        receipt.ack=1;
        assert(amd64_boot_exec_receipt(p->p_endpoint,&receipt)==OK);
        assert(!exec_receipts[2].identity.transaction);
        puts("PASS: actual final exec retires only predecessor in alternating slots");
    }
    for(int bad=0;bad<6;++bad) {
        struct service_root *prior=setup(0);
        switch(bad) {
        case 0: snapshot_ok=0;break;
        case 1: fixture[1].phys=fixture[0].phys;break;
        case 2: fixture[2].phys++;break;
        case 3: fixture[0].phys=13*PAGE;break;
        case 4: prior->arena.words++;break;
        case 5: offsets[0]=prior->private_offset;released_roots.count=1;break;
        }
        struct amd64_kernel_user_leaf leaves[PT64_BOOT_BIND_PAGES+1];size_t n=0;
        unsigned char roles[PT64_BOOT_BIND_PAGES];
        assert(private_root_retire_preflight(prior,leaves,roles,&n)!=OK);
        assert(n==0&&marked(10*PAGE)&&marked(11*PAGE)&&marked(12*PAGE)&&prior->retired);
    }
    puts("PASS: malformed retire inventory, duplicate ownership or already returned root does not mutate live state");
    for (unsigned i=0;i<32;++i) {
        struct service_root *prior=setup(i%2);
        uint64_t pa=10*PAGE;
        assert(amd64_frame_pin(&frame_roles,10));
        assert(amd64_frame_share(&frame_roles,10));
        assert(amd64_frame_share(&frame_roles,10));
        assert(amd64_frame_share(&frame_roles,10)); /* another root */
        fixture[0]=(struct amd64_kernel_user_leaf){MINIX_AMD64_USER_ANON_BASE,pa,AMD64_ROOT_USER};
        fixture[1]=(struct amd64_kernel_user_leaf){MINIX_AMD64_USER_ANON_BASE+PAGE,pa,AMD64_ROOT_USER};
        struct amd64_kernel_user_leaf leaves[PT64_BOOT_BIND_PAGES+1];size_t n=0;
        unsigned char roles[PT64_BOOT_BIND_PAGES];
        unsigned before=amd64_frame_readers(&frame_roles,10);
        fixture[1].prot|=2; /* a writable alias must never pass */
        assert(private_root_retire_preflight(prior,leaves,roles,&n)!=OK && n==0);
        fixture[1].prot=AMD64_ROOT_USER;
        uint64_t saved=fixture[1].va;fixture[1].va=0x401000;
        assert(private_root_retire_preflight(prior,leaves,roles,&n)!=OK && n==0);
        fixture[1].va=saved;
        cache_readers[10]=1;
        assert(private_root_retire_preflight(prior,leaves,roles,&n)!=OK && n==0);
        cache_readers[10]=before;
        assert(private_root_retire_preflight(prior,leaves,roles,&n)==OK && n==2);
        assert(amd64_frame_readers(&frame_roles,10)==3);
        if(i%2) assert(amd64_frame_unpin(&frame_roles,10));
        assert(roles[0]==NATIVE_RETIRE_BORROWED&&roles[1]==NATIVE_RETIRE_BORROWED);
        private_root_retire(prior,leaves,roles,n);
        assert(amd64_frame_readers(&frame_roles,10)==1);
        assert(marked(pa) && !amd64_frame_available(&frame_roles,10));
        assert(amd64_frame_cached(&frame_roles,10)==!(i%2));
        assert(amd64_frame_unshare(&frame_roles,10));
        assert(marked(pa));
    }
    puts("PASS: actual root retirement preserves independent cache owners and sibling read-only leaves (32 lifecycles)");
    for (unsigned i=0;i<32;++i) {
        struct service_root *prior=setup(i%2);
        assert(amd64_frame_pin(&frame_roles,11));
        assert(amd64_frame_share(&frame_roles,11));
        assert(amd64_frame_share(&frame_roles,11)); /* another ordinary reader */
        fixture[1]=(struct amd64_kernel_user_leaf){MINIX_AMD64_USER_ANON_BASE,11*PAGE,AMD64_ROOT_USER};
        struct amd64_kernel_user_leaf leaves[PT64_BOOT_BIND_PAGES+1];size_t n=0;
        unsigned char roles[PT64_BOOT_BIND_PAGES];
        assert(private_root_retire_preflight(prior,leaves,roles,&n)==OK&&n==2);
        assert(roles[0]==NATIVE_RETIRE_OWNED&&roles[1]==NATIVE_RETIRE_BORROWED);
        private_root_retire(prior,leaves,roles,n);
        assert(!marked(10*PAGE)&&marked(11*PAGE)&&marked(12*PAGE));
        assert(amd64_frame_cached(&frame_roles,11)&&amd64_frame_readers(&frame_roles,11)==1);
        assert(amd64_frame_unshare(&frame_roles,11));
        assert(amd64_frame_unpin(&frame_roles,11));
    }
    puts("PASS: typed root retirement preserves independent owned and borrowed lifetimes (32 lifecycles)");
    for (unsigned i=0;i<32;++i) {
        struct service_root *prior=setup(i%2);
        struct proc *p=&procs[2];
        uint64_t old_root=prior->arena.base,current_root=p->p_seg.p_cr3;
        amd64_boot_exec_finish(p);
        assert(exec_receipts[2].completed);
        /* The normal successor exits before VM reaps the predecessor. */
        fixture[0]=(struct amd64_kernel_user_leaf){0x400000,12*PAGE,AMD64_ROOT_USER};
        fixture[1]=(struct amd64_kernel_user_leaf){boot.public_page.user_va,boot.public_page.phys,AMD64_ROOT_USER};
        fixture_count=2;p->p_rts_flags=RTS_PROC_STOP;
        assert(release_address_space(p)==OK);
        p->empty=1; /* do_clear's ordinary free-slot publication */
        assert(exec_receipts[2].identity.old_root==old_root&&
            exec_receipts[2].identity.new_root==current_root&&
            exit_receipts[2].root==current_root);
        assert(!marked(10*PAGE)&&!marked(11*PAGE)&&!marked(12*PAGE));
        proc_ptr=initial_vm;
        struct pt64_exec_retirement_receipt_request receipt=exec_receipts[2].identity;
        struct pt64_exit_retirement_request exit_req={.root=current_root,.count=1,
            .pages={{0x400000,12*PAGE,AMD64_ROOT_USER}},.role={NATIVE_RETIRE_OWNED}};
        assert(amd64_boot_exit_receipt(p->p_endpoint,&exit_req)==OK);
        assert(amd64_boot_exec_receipt(p->p_endpoint,&receipt)==OK);
        receipt.ack=1;
        assert(amd64_boot_exec_receipt(p->p_endpoint,&receipt)==OK);
        exit_req.ack=1;
        assert(amd64_boot_exit_receipt(p->p_endpoint,&exit_req)==OK);
        assert(!exec_receipts[2].identity.transaction&&!exit_receipts[2].root);
        assert(released_roots.count==2);
    }
    puts("PASS: completed predecessor receipt survives ordinary SYS_CLEAR and VM acknowledges both generations (32 lifecycles)");
    return 0;
}
C
${CC:-cc} -std=gnu17 -Wall -Wextra -Werror ${EXEC_RETIRE_TEST_CFLAGS:-} \
    -I"$root/minix/kernel/arch/x86_64/include" "$tmp/test.c" -o "$tmp/test"
"$tmp/test"
