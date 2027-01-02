#!/bin/sh
# Execute the actual VM retirement coordination against inert owned records.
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
#define NR_BOOT_MODULES 2
#define NR_PROCS 4
#define PT64_BOOT_BIND_PAGES 8
#define VM_PAGE_SIZE UINT64_C(4096)
#define MINIX_AMD64_BOOT_ALLOC_LIMIT UINT64_C(0x80000000)
#define ENOMEM (-12)
#define E2BIG (-7)
#define ENOTSUP (-86)
#define VMCTL_AMD64_EXEC_RECEIPT 54
#define VMCTL_AMD64_EXIT_RECEIPT 46
#define SYS_VMCTL 1
#define VM_PT64_OK 0
#define PT64_VM_SEALED 3
#define PT64_VM_INACTIVE 2
#define VMF_INUSE 1
#define VMF_EXITING 2
#define OK 0
#define EFAULT (-14)
#define EBUSY (-16)
#define EINVAL (-22)
#define NONE (-1)
#define __arraycount(a) (sizeof(a)/sizeof((a)[0]))
typedef int endpoint_t;
typedef uintptr_t vir_bytes;
typedef uint64_t phys_bytes;
typedef uint64_t u64_t;
struct vm_pt64_page {int x;};
struct vm_pt64_user_page {uint64_t va,phys;unsigned prot;};
struct pt64_vm_boot_page {uint64_t va,phys;unsigned prot;};
struct private_pt {struct {size_t count;} arena;int kernel_endpoint,fork_root;uint64_t kernel_root;};
typedef struct {int state;struct private_pt *slot;int pt_tree;} pt_t;
struct vmproc {
    int vm_slot,vm_endpoint,vm_flags;
    void *vm_boot;
    unsigned vm_total;
    uintptr_t vm_boot_heap_floor;
    pt_t vm_pt;
};
static struct vmproc vmproc[NR_PROCS];
static struct retired_exec_slot {struct vmproc image;int valid;size_t journal_count;endpoint_t journal_endpoint;phys_bytes journal_root,journal_new_root;uint64_t journal_transaction;} retired_execs[NR_PROCS];
static struct private_pt oldslot,newslot,stagedslot;
static struct {
    struct vmproc vmp;
    struct {struct pt64_vm_boot_page pages[8];struct {struct {size_t page_count;} image;} service;} bind;
    endpoint_t target;
    int prepared;
} exec_pending;
static struct vm_pt64_page boot_region_seen[8];
static int check_ok=1,bind_ok=1,snapshot_ok=1,inventory_ok=1,dma_owner;
static int release_pinned,release_anon,release_tree,release_staged;
static struct private_pt *inventory_fail_slot;
static unsigned live_preflight,prior_preflight,abort_calls,transition_ends;
static int transition_active;
static int abort_result,alias_mode,exit_receipt_result;
static unsigned exit_checks,exit_acks,expected_release_count;
static unsigned exec_checks,exec_acks;
typedef struct {int SVMCTL_WHO,SVMCTL_PARAM,SVMCTL_VALUE;void *SVMCTL_PTROOT_V;phys_bytes SVMCTL_PTROOT;} message;
#define panic(...) assert(0)
static struct private_pt *private_slot(pt_t *pt) {return pt->slot;}
static int vm_dma_has_owner(int ep) {(void)ep;return dma_owner;}
static int pt_bind(pt_t *pt,struct vmproc *p) {assert(pt==&p->vm_pt);return bind_ok?OK:EFAULT;}
static int pt_checkrange(pt_t *pt,vir_bytes va,size_t n,int wr)
{assert(pt==&vmproc[2].vm_pt&&va==0x500000&&n==1&&wr==0);return check_ok?OK:EFAULT;}
static int vm_pt64_snapshot_user(int *tree,struct vm_pt64_page *seen,
    size_t sc,size_t arena,struct vm_pt64_user_page *pages,size_t cap,size_t *count)
{
    assert(tree&&seen&&sc&&arena&&cap);
    if(!snapshot_ok)return EFAULT;
    pages[0]=(struct vm_pt64_user_page){0x400000,0x10000+0x1000*(unsigned)*tree,4};
    *count=1;return OK;
}
static int map_retired_exec_inventory(struct vmproc *p,
    struct vm_pt64_user_page *pages,size_t *count,size_t cap,int allow_anon)
{
    assert(p&&pages[0].va==0x400000&&*count==1&&cap&&allow_anon==1);
    if(p->vm_pt.slot==&newslot) live_preflight++;
    if(p->vm_pt.slot==&oldslot) prior_preflight++;
    if(!inventory_ok||p->vm_pt.slot==inventory_fail_slot)return EFAULT;
    if(allow_anon) {
        pages[1]=(struct vm_pt64_user_page){0x600000,0x20000+0x1000*(unsigned)p->vm_pt.pt_tree,6};
        *count=2;
    }
    if (p->vm_pt.slot==&oldslot) {
        if(alias_mode==1) pages[0].phys=0x11000;
        if(alias_mode==2) pages[0].phys=0x21000;
        if(alias_mode==3 && allow_anon) pages[1].phys=0x11000;
        if(alias_mode==4 && allow_anon) pages[1].phys=0x21000;
    }
    return OK;
}
static void map_boot_regions_clear(struct vmproc *p)
{
    assert(p->vm_pt.state==PT64_VM_INACTIVE);
    if(p==&exec_pending.vmp) {assert(p->vm_pt.slot==&stagedslot);release_staged++;}
    else assert(0);
    p->vm_total=0;
}
static int map_free_proc(struct vmproc *p)
{assert(p->vm_pt.state==PT64_VM_INACTIVE);if(p->vm_pt.slot->fork_root)release_pinned++;p->vm_total=0;release_anon++;return OK;}
static void pt_discard_boot_clone(pt_t *pt,struct pt64_vm_boot_page *pages,size_t count)
{
    assert(pt->state==PT64_VM_INACTIVE&&pages[0].phys==0x10000+0x1000*(unsigned)pt->pt_tree&&count==1);
    pt->state=0;release_tree++;
}
static int vfs_image_transition_held(endpoint_t ep)
{return ep==42&&transition_active;}
static int vfs_image_transition_end(endpoint_t ep)
{
    assert(ep==42&&transition_active&&release_staged==1&&release_tree==1);
    transition_active=0;++transition_ends;return OK;
}
static int native_exec_abort_receipts(endpoint_t ep)
{assert(ep==42);abort_calls++;return abort_result;}
C
extract() {
    awk -v fn="$1" -v ret="$2" '$0 ~ "^"fn"\\(" {p=1;print ret} p{print} p&&/^}/{found=1;exit} END{if(!found)exit 1}' "$root/minix/servers/vm/arch/x86_64/pagetable.c" >> "$tmp/test.c"
}
sed -n '/^enum vm_native_predecessor_kind {/,/^};/p; /^struct vm_native_predecessor_page {/,/^};/p' "$root/minix/servers/vm/region.h" >> "$tmp/test.c"
awk '/^#define NATIVE_RETIRED_JOURNAL_PAGES/{p=1} /^static int native_retired_journal_reserve\(/{p=0} p{print}' "$root/minix/servers/vm/arch/x86_64/pagetable.c" >> "$tmp/test.c"
sed -n '/^static int native_retired_journal_reserve(/,/^}/p; /^static int native_retired_journal_matches(/,/^}/p; /^static int native_retired_journal_release(/,/^}/p' "$root/minix/servers/vm/arch/x86_64/pagetable.c" >> "$tmp/test.c"
sed -n '/^struct pt64_exec_retirement_receipt_request {/,/^};/p; /^enum pt64_exec_previous_role {/,/^};/p; /^struct pt64_exit_retirement_request {/,/^};/p' "$root/minix/servers/vm/arch/x86_64/pt64_vm_boot_image.h" >> "$tmp/test.c"
cat >> "$tmp/test.c" <<'C'
static int _kernel_call(int call,message *m)
{
    if (m->SVMCTL_PARAM==VMCTL_AMD64_EXIT_RECEIPT) {
        const struct pt64_exit_retirement_request *exit=m->SVMCTL_PTROOT_V;
        assert(call==SYS_VMCTL && m->SVMCTL_WHO==42 && !m->SVMCTL_PTROOT && m->SVMCTL_VALUE==sizeof(*exit));
        assert(exit->root==0x300000 && exit->count==2 && exit->pages[0].va==0x400000 &&
            exit->pages[0].phys==0x11000 && exit->pages[1].va==0x600000 && exit->pages[1].phys==0x21000);
        assert(exit->role[0]==PT64_EXEC_PREVIOUS_OWNED && exit->role[1]==PT64_EXEC_PREVIOUS_OWNED);
        if (!exit->ack) {assert(!release_tree);++exit_checks;return exit_receipt_result;}
        assert(exit->ack==1 && (unsigned)release_tree==expected_release_count && exit_checks && exit_receipt_result==OK && !exit_acks);
        ++exit_acks;return OK;
    }
    const struct pt64_exec_retirement_receipt_request *req=m->SVMCTL_PTROOT_V;
    assert(call==SYS_VMCTL&&m->SVMCTL_PARAM==VMCTL_AMD64_EXEC_RECEIPT&&
        m->SVMCTL_WHO==42&&!m->SVMCTL_PTROOT&&m->SVMCTL_VALUE==sizeof(*req));
    assert(req->transaction==7&&req->old_root==0x200000&&req->new_root==0x300000&&
        req->resident_count==2&&req->owned_count==2&&!req->borrowed_count);
    if(!req->ack) {assert(!release_tree);++exec_checks;return OK;}
    assert(req->ack==1&&exec_checks&&!exec_acks&&
        release_tree==((vmproc[2].vm_flags&VMF_EXITING)?2:1));
    ++exec_acks;return OK;
}
/* The fixture's inert region producer mirrors its two known ordinary
 * owner records. The actual journal reservation/comparison/release and
 * the actual release coordinator are extracted from production source. */
static int map_native_predecessor_inventory(const struct vmproc *p,
    const struct vm_pt64_user_page *pinned,size_t np,
    struct vm_native_predecessor_page *out,size_t *count,size_t cap)
{
    assert(p&&pinned&&np==1&&out&&count&&cap>=2);
    assert(p->vm_pt.state==PT64_VM_SEALED&&p->vm_total==8192);
    out[0]=(struct vm_native_predecessor_page){.va=pinned[0].va,
        .phys=pinned[0].phys,.prot=pinned[0].prot,.kind=VM_NATIVE_PREDECESSOR_PINNED};
    out[1]=(struct vm_native_predecessor_page){.va=0x600000,
        .phys=0x20000+0x1000*(unsigned)p->vm_pt.pt_tree,.prot=6,
        .kind=VM_NATIVE_PREDECESSOR_ANON};
    *count=2;return OK;
}
/* These existing ordinary root fixtures contain no live file leaves.
 * Do not fabricate a successful file-leaf kernel verification. */
static int pt_verify_native_predecessor_files(struct vmproc *p,
    const struct vm_native_predecessor_page *pages,size_t count)
{(void)p;(void)pages;(void)count;return EFAULT;}
static void fixture_reserve(int slot)
{
    struct vmproc *old=&retired_execs[slot].image;
    struct vm_native_predecessor_page pages[2];
    struct vm_pt64_user_page pinned={0x400000,0x10000+0x1000*(unsigned)old->vm_pt.pt_tree,4};
    size_t count=0;
    assert(map_native_predecessor_inventory(old,&pinned,1,pages,&count,2)==OK&&count==2);
    assert(native_retired_journal_reserve(slot,old->vm_endpoint,
        old->vm_pt.slot->kernel_root,pages,count)==OK);
    retired_execs[slot].journal_transaction=7;
    retired_execs[slot].journal_new_root=0x300000;
    retired_execs[slot].valid=1;
}
C
sed -n '/^static int native_retired_journal_counts(/,/^}/p; /^static int native_exec_receipt(/,/^}/p' "$root/minix/servers/vm/arch/x86_64/pagetable.c" >> "$tmp/test.c"
sed -n '/^static int native_predecessor_exec_projection(/,/^}/p; /^static int native_predecessor_fork_projection(/,/^}/p' "$root/minix/servers/vm/arch/x86_64/pagetable.c" >> "$tmp/test.c"
sed -n '/^static int native_retirement_inventories_compatible(/,/^}/p' "$root/minix/servers/vm/arch/x86_64/pagetable.c" >> "$tmp/test.c"
extract pt_release_image_preflight 'static int'
extract pt_release_image 'static void'
extract pt_reap_native_exec 'void'
extract native_exit_receipt 'static int'
extract pt_release_user_root 'int'
extract pt_abort_native_exec 'int'
cat >> "$tmp/test.c" <<'C'
static void reset(int fork)
{
    memset(vmproc,0,sizeof(vmproc));memset(retired_execs,0,sizeof(retired_execs));
    memset(retired_journal_owner,0,sizeof(retired_journal_owner));
    memset(retired_journal,0,sizeof(retired_journal));
    memset(&exec_pending,0,sizeof(exec_pending));
    oldslot=(struct private_pt){.arena={8},.kernel_endpoint=42,.fork_root=fork,.kernel_root=0x200000};
    newslot=(struct private_pt){.arena={8},.kernel_endpoint=42,.kernel_root=0x300000};
    vmproc[2]=(struct vmproc){.vm_slot=2,.vm_endpoint=42,.vm_flags=VMF_INUSE,
        .vm_total=8192,.vm_boot_heap_floor=0x500000,.vm_pt={PT64_VM_SEALED,&newslot,1}};
    retired_execs[2]=(struct retired_exec_slot){.image={.vm_slot=2,.vm_endpoint=42,
        .vm_flags=VMF_INUSE,.vm_total=8192,.vm_pt={PT64_VM_SEALED,&oldslot,2}}};
    fixture_reserve(2);
    check_ok=bind_ok=snapshot_ok=inventory_ok=1;dma_owner=0;
    release_pinned=release_anon=release_tree=release_staged=0;
    inventory_fail_slot=NULL;live_preflight=prior_preflight=abort_calls=exit_checks=exit_acks=0;
    abort_result=exit_receipt_result=OK;expected_release_count=2;
    transition_active=0;transition_ends=0;
    exec_checks=exec_acks=0;
}
int main(void)
{
    /* Ordinary typed metadata accounting: file holes are not physical
     * frames and a borrowed page is not owned by either user image. */
    reset(0);
    uint32_t resident=0,owned=0,borrowed=0;
    assert(native_retired_journal_counts(&retired_execs[2],&resident,&owned,&borrowed)==OK);
    assert(resident==2 && owned==2 && borrowed==0);
    assert(native_retired_journal_release(2)==OK);
    retired_execs[2].valid=0;
    const struct vm_native_predecessor_page mixed[]={
        {.va=0x400000,.phys=0x11000,.kind=VM_NATIVE_PREDECESSOR_PINNED},
        {.va=0x500000,.phys=0x21000,.kind=VM_NATIVE_PREDECESSOR_ANON},
        {.va=0x600000,.phys=0x31000,.dev=1,.ino=9,.kind=VM_NATIVE_PREDECESSOR_PRIVATE_COW},
        {.va=0x601000,.phys=0x41000,.dev=1,.ino=9,.file_offset=4096,.kind=VM_NATIVE_PREDECESSOR_BORROWED},
        {.va=0x602000,.phys=0x41000,.dev=1,.ino=9,.file_offset=4096,.kind=VM_NATIVE_PREDECESSOR_BORROWED},
        {.va=0x603000,.dev=1,.ino=9,.file_offset=8192,.kind=VM_NATIVE_PREDECESSOR_FILE_HOLE}
    };
    assert(native_retired_journal_reserve(2,42,0x200000,mixed,__arraycount(mixed))==OK);
    retired_execs[2].valid=1;
    assert(native_retired_journal_counts(&retired_execs[2],&resident,&owned,&borrowed)==OK);
    assert(resident==5 && owned==3 && borrowed==2);
    struct pt64_vm_boot_page exec_pages[PT64_BOOT_BIND_PAGES];
    struct vm_pt64_user_page fork_pages[PT64_BOOT_BIND_PAGES];
    unsigned char exec_roles[PT64_BOOT_BIND_PAGES];size_t exec_n=0,fork_n=0;
    assert(native_predecessor_exec_projection(mixed,__arraycount(mixed),exec_pages,
        exec_roles,PT64_BOOT_BIND_PAGES,&exec_n)==OK && exec_n==5);
    assert(exec_roles[0]==PT64_EXEC_PREVIOUS_OWNED && exec_roles[2]==PT64_EXEC_PREVIOUS_OWNED &&
        exec_roles[3]==PT64_EXEC_PREVIOUS_BORROWED && exec_roles[4]==PT64_EXEC_PREVIOUS_BORROWED);
    assert(native_predecessor_fork_projection(mixed,__arraycount(mixed),fork_pages,
        PT64_BOOT_BIND_PAGES,&fork_n)==OK && fork_n==3);
    assert(fork_pages[2].va==mixed[2].va && fork_pages[2].phys==mixed[2].phys);
    puts("PASS: exec retains exact resident roles; fork copies only owned leaves, file holes remain lazy");
    assert(native_retired_journal_release(2)==OK);
    const struct vm_native_predecessor_page successor[]={
        {.va=0x400000,.phys=0x51000,.kind=VM_NATIVE_PREDECESSOR_PINNED},
        {.va=0x500000,.phys=0x61000,.kind=VM_NATIVE_PREDECESSOR_ANON},
        {.va=0x600000,.phys=0x41000,.dev=1,.ino=9,.file_offset=4096,.kind=VM_NATIVE_PREDECESSOR_BORROWED},
        {.va=0x601000,.dev=1,.ino=9,.file_offset=8192,.kind=VM_NATIVE_PREDECESSOR_FILE_HOLE}
    };
    assert(native_retirement_inventories_compatible(mixed,__arraycount(mixed),
        successor,__arraycount(successor))==OK);
    assert(native_retirement_inventories_compatible(successor,__arraycount(successor),
        mixed,__arraycount(mixed))==OK);
    puts("PASS: ordinary predecessor and successor share file references without owning one another's frames");
    puts("PASS: native typed retirement journal distinguishes resident, owned, borrowed and lazy file slots");
    for(int fork=0;fork<2;++fork) {
        reset(fork);
        check_ok=0;pt_reap_native_exec();
        assert(retired_execs[2].valid&&!release_tree);
        check_ok=1;bind_ok=0;pt_reap_native_exec();
        assert(retired_execs[2].valid&&!release_tree);
        bind_ok=1;inventory_ok=0;pt_reap_native_exec();
        assert(retired_execs[2].valid&&!release_tree);
        inventory_ok=1;dma_owner=1;pt_reap_native_exec();
        assert(retired_execs[2].valid&&!release_tree);
        dma_owner=0;vmproc[2].vm_endpoint++;
        pt_reap_native_exec();assert(retired_execs[2].valid&&!release_tree);
        vmproc[2].vm_endpoint--;
        pt_reap_native_exec();
        assert(!retired_execs[2].valid&&release_tree==1&&release_pinned==fork&&release_anon==1);
        assert(exec_checks==1&&exec_acks==1);
        assert(!retired_execs[2].journal_count);
        for(size_t i=0;i<NATIVE_RETIRED_JOURNAL_PAGES;++i)assert(!retired_journal_owner[i]);
        assert(oldslot.kernel_root==0&&newslot.kernel_root==0x300000&&vmproc[2].vm_total==8192);
        pt_reap_native_exec();assert(release_tree==1);
        puts("PASS: confirmed active root reaps predecessor exactly once, pinned and anonymous owners separate");
    }
    for(int fork=0;fork<2;++fork) {
        reset(fork);vmproc[2].vm_flags|=VMF_EXITING;
        struct vmproc live=vmproc[2];struct retired_exec_slot prior=retired_execs[2];
        struct private_pt live_root=newslot,prior_root=oldslot;
        inventory_ok=0;assert(pt_release_user_root(&vmproc[2])==EFAULT&&!release_tree);
        assert(live_preflight==1&&!prior_preflight);
        inventory_ok=1;inventory_fail_slot=&oldslot;
        assert(pt_release_user_root(&vmproc[2])==EFAULT);
        assert(live_preflight==2&&prior_preflight==1);
        assert(!release_tree&&!release_anon&&!release_pinned);
        assert(!memcmp(&live,&vmproc[2],sizeof(live))&&!memcmp(&prior,&retired_execs[2],sizeof(prior)));
        assert(!memcmp(&live_root,&newslot,sizeof(live_root))&&!memcmp(&prior_root,&oldslot,sizeof(prior_root)));
        inventory_fail_slot=NULL;
        /* A valid VM inventory and PM exit flag are not proof of kernel
         * retirement. Do not free or acknowledge a refused receipt. */
        assert(!exit_checks&&!exit_acks);
        exit_receipt_result=EBUSY;
        assert(pt_release_user_root(&vmproc[2])==EBUSY&&exit_checks==1&&!exit_acks&&!release_tree);
        assert(!memcmp(&live,&vmproc[2],sizeof(live))&&!memcmp(&prior,&retired_execs[2],sizeof(prior)));
        assert(!memcmp(&live_root,&newslot,sizeof(live_root))&&!memcmp(&prior_root,&oldslot,sizeof(prior_root)));
        exit_receipt_result=OK;
        assert(pt_release_user_root(&vmproc[2])==OK&&release_tree==2&&release_anon==2&&release_pinned==fork&&!retired_execs[2].valid);
        assert(!retired_execs[2].journal_count);
        for(size_t i=0;i<NATIVE_RETIRED_JOURNAL_PAGES;++i)assert(!retired_journal_owner[i]);
        assert(!oldslot.kernel_root&&!newslot.kernel_root&&exit_checks==2&&exit_acks==1);
        assert(exec_checks==1&&exec_acks==1);
        assert(pt_release_user_root(&vmproc[2])==EFAULT&&release_tree==2);
    }
    puts("PASS: exit validates both inventories and exact kernel retirement receipt before release; acknowledgement follows release");
    reset(0);
    /* Ordinary exit without a predecessor, also refuse while an active
     * unpublished image belongs to this exact endpoint. */
    assert(native_retired_journal_release(2)==OK);
    memset(&retired_execs[2],0,sizeof retired_execs[2]);
    vmproc[2].vm_flags|=VMF_EXITING;expected_release_count=1;
    exec_pending.target=42;exec_pending.prepared=1;
    assert(pt_release_user_root(&vmproc[2])==EBUSY&&!exit_checks&&!release_tree);
    exec_pending.target=43; /* unrelated transaction is not this owner */
    assert(pt_release_user_root(&vmproc[2])==OK&&release_tree==1&&exit_acks==1);
    assert(exec_pending.prepared&&exec_pending.target==43);
    assert(!exec_checks&&!exec_acks);
    puts("PASS: single-image exit refuses its own pending stage and preserves an unrelated stage");
    for (int fork=0;fork<2;++fork) {
        for (int alias=1;alias<=(fork?2:4);++alias) {
            reset(fork);
            alias_mode=alias;
            pt_reap_native_exec();
            assert(retired_execs[2].valid && !release_tree && !release_anon && !release_pinned);
            vmproc[2].vm_flags|=VMF_EXITING;
            assert(pt_release_user_root(&vmproc[2])==EFAULT);
            assert(retired_execs[2].valid && !release_tree && !release_anon && !release_pinned);
            alias_mode=0;
            assert(pt_release_user_root(&vmproc[2])==OK && release_tree==2);
        }
    }
    puts("PASS: exec reap and exit reject shared pinned/anonymous frames before release and allow a corrected retry");
    reset(0);
    /* A staged exec has no predecessor in its own slot. Keep an
     * unrelated retired record to prove that abort does not reap it. */
    assert(native_retired_journal_release(2)==OK);
    retired_execs[3]=retired_execs[2];retired_execs[3].valid=0;
    retired_execs[3].image.vm_slot=3;retired_execs[3].image.vm_endpoint=43;
    vmproc[3].vm_slot=3;vmproc[3].vm_endpoint=43;
    oldslot.kernel_endpoint=43;fixture_reserve(3);
    memset(&retired_execs[2],0,sizeof retired_execs[2]);
    stagedslot=(struct private_pt){.arena={8},.kernel_endpoint=NONE};
    exec_pending.target=42;exec_pending.prepared=1;transition_active=1;
    exec_pending.vmp=(struct vmproc){.vm_slot=2,.vm_endpoint=NONE,.vm_total=4096,
        .vm_pt={PT64_VM_INACTIVE,&stagedslot,3}};
    exec_pending.bind.pages[0]=(struct pt64_vm_boot_page){0x400000,0x13000,4};
    exec_pending.bind.service.image.page_count=1;
    unsigned char pending[sizeof exec_pending];memcpy(pending,&exec_pending,sizeof pending);
    struct vmproc live=vmproc[2];struct retired_exec_slot prior=retired_execs[3];
    struct vmproc wrong={.vm_endpoint=43};
    assert(pt_abort_native_exec(NULL)==EINVAL&&pt_abort_native_exec(&wrong)==EINVAL&&!abort_calls);
    abort_result=EFAULT;
    assert(pt_abort_native_exec(&vmproc[2])==EFAULT&&abort_calls==1);
    assert(transition_active&&!transition_ends);
    assert(!release_tree&&!release_staged&&!memcmp(pending,&exec_pending,sizeof pending));
    assert(!memcmp(&live,&vmproc[2],sizeof live)&&!retired_execs[2].valid&&!memcmp(&prior,&retired_execs[3],sizeof prior));
    abort_result=OK;
    assert(pt_abort_native_exec(&vmproc[2])==OK&&abort_calls==2);
    assert(!transition_active&&transition_ends==1);
    assert(!exec_pending.prepared&&release_staged==1&&release_tree==1&&!release_anon&&!release_pinned);
    assert(!memcmp(&live,&vmproc[2],sizeof live)&&!retired_execs[2].valid&&!memcmp(&prior,&retired_execs[3],sizeof prior));
    assert(pt_abort_native_exec(&vmproc[2])==EINVAL&&abort_calls==2&&release_staged==1&&release_tree==1);
    assert(retired_execs[3].journal_count==2);
    size_t retained=0;
    for(size_t i=0;i<NATIVE_RETIRED_JOURNAL_PAGES;++i)if(retired_journal_owner[i]==4)++retained;
    assert(retained==2);
    puts("PASS: staged exec abort waits for kernel acknowledgement, preserves other images and frees only once");
    return 0;
}
C
${CC:-cc} -std=c17 -Wall -Wextra -Werror ${EXEC_RETIRE_TEST_CFLAGS:-} "$tmp/test.c" -o "$tmp/test"
"$tmp/test"

# Exercise actual read/ack kernel gate against inert records. There is no
# host IPC, scheduling, physical memory access or real process creation.
cat > "$tmp/receipt.c" <<'C'
#include <assert.h>
#include <stdint.h>
#include <string.h>
#include <stdio.h>
#define NR_BOOT_MODULES 2
#define NR_PROCS 4
#define EPERM (-1)
#define EBUSY (-16)
#define EFAULT (-14)
#define EINVAL (-22)
#define ENOMEM (-12)
#define PT64_BOOT_BIND_PAGES 8
#define NATIVE_RETIRE_OWNED 1
#define NATIVE_RETIRE_BORROWED 2
#define OK 0
#define _ENDPOINT_P(x) ((x)%100)
typedef int endpoint_t;
typedef uint64_t phys_bytes;
struct proc { endpoint_t p_endpoint; int empty;
    struct { phys_bytes p_cr3; void *p_cr3_v; size_t p_cr3_pages; int p_cr3_phys_bits; } p_seg; };
static struct proc slots[NR_PROCS];
static struct proc *initial_vm=&slots[1], *current;
static int active=1;
static struct native_exit_receipt { endpoint_t endpoint; phys_bytes root; uint32_t count; int checked; } exit_receipts[NR_PROCS];
struct pt64_vm_boot_page {uint64_t va,phys;unsigned prot;};
struct amd64_kernel_user_leaf {uint64_t va,phys;unsigned prot;};
static struct {struct {uint64_t transaction;} identity;} exec_receipts[NR_PROCS];
#define get_cpulocal_var(x) current
#define proc_addr(n) (&slots[n])
#define isemptyp(p) ((p)->empty)
static int amd64_boot_kernel_active(void){ return active; }
C
sed -n '/^static int private_root_retirement_counts(/,/^}/p' "$root/minix/kernel/arch/x86_64/boot_vm.c" >> "$tmp/receipt.c"
sed -n '/^struct pt64_exit_retirement_request {/,/^};/p' "$root/minix/servers/vm/arch/x86_64/pt64_vm_boot_image.h" >> "$tmp/receipt.c"
awk '/^#define NATIVE_EXIT_JOURNAL_PAGES/{p=1} /^\/\* Per-generation completion/{p=0} p{print}' "$root/minix/kernel/arch/x86_64/boot_vm.c" >> "$tmp/receipt.c"
sed -n '/^static int native_exit_journal_reserve(/,/^}/p; /^static int native_exit_journal_matches(/,/^}/p; /^static void native_exit_journal_release(/,/^}/p' "$root/minix/kernel/arch/x86_64/boot_vm.c" >> "$tmp/receipt.c"
awk '/^amd64_boot_exit_receipt\(/ {print "int";p=1;n++} p{print} p&&/^}/{exit} END{if(n!=1)exit 1}' "$root/minix/kernel/arch/x86_64/boot_vm.c" >> "$tmp/receipt.c"
cat >> "$tmp/receipt.c" <<'C'
static const struct amd64_kernel_user_leaf ordinary_leaves[]={
    {0x400000,0x10000,4},{0x500000,0x20000,4}
};
static const unsigned char ordinary_roles[]={NATIVE_RETIRE_OWNED,NATIVE_RETIRE_BORROWED};
static int fixture_exit_receipt(endpoint_t ep,phys_bytes root,int ack)
{
    struct pt64_exit_retirement_request req={.root=root,.ack=ack,.count=2};
    for(size_t i=0;i<2;++i){req.pages[i]=(struct pt64_vm_boot_page){ordinary_leaves[i].va,ordinary_leaves[i].phys,ordinary_leaves[i].prot};req.role[i]=ordinary_roles[i];}
    return amd64_boot_exit_receipt(ep,&req);
}
int main(void)
{
    const unsigned char roles[]={NATIVE_RETIRE_OWNED,NATIVE_RETIRE_OWNED,
        NATIVE_RETIRE_OWNED,NATIVE_RETIRE_BORROWED,NATIVE_RETIRE_BORROWED};
    uint32_t owned=0,borrowed=0;
    assert(private_root_retirement_counts(roles,sizeof(roles),&owned,&borrowed)==OK);
    assert(owned==3 && borrowed==2);
    puts("PASS: kernel independently counts owned and borrowed resident leaf roles");
    const endpoint_t ep=102;
    const phys_bytes root=UINT64_C(0x12345000);
    slots[2].p_endpoint=ep; current=initial_vm;
    assert(native_exit_journal_reserve(2,ordinary_leaves,ordinary_roles,2)==OK);
    exit_receipts[2]=(struct native_exit_receipt){.endpoint=ep,.root=root,.count=2};
    struct native_exit_receipt saved=exit_receipts[2];
    assert(fixture_exit_receipt(ep,root,0)==EBUSY); /* not cleared */
    slots[2].empty=1;
    assert(fixture_exit_receipt(ep,root,1)==EPERM); /* no check */
    assert(fixture_exit_receipt(202,root,0)==EBUSY); /* other generation */
    assert(fixture_exit_receipt(ep,root+4096,0)==EBUSY);
    assert(fixture_exit_receipt(101,root,0)==EPERM); /* static slot */
    assert(fixture_exit_receipt(104,root,0)==EPERM);
    assert(fixture_exit_receipt(ep,0,0)==EPERM);
    assert(fixture_exit_receipt(ep,root,2)==EPERM);
    active=0;assert(fixture_exit_receipt(ep,root,0)==EPERM);active=1;
    current=&slots[0];assert(fixture_exit_receipt(ep,root,0)==EPERM);current=initial_vm;
    slots[2].p_seg.p_cr3=root;assert(fixture_exit_receipt(ep,root,0)==EBUSY);slots[2].p_seg.p_cr3=0;
    slots[2].p_seg.p_cr3_v=&slots[2];assert(fixture_exit_receipt(ep,root,0)==EBUSY);slots[2].p_seg.p_cr3_v=NULL;
    slots[2].p_seg.p_cr3_pages=1;assert(fixture_exit_receipt(ep,root,0)==EBUSY);slots[2].p_seg.p_cr3_pages=0;
    slots[2].p_seg.p_cr3_phys_bits=32;assert(fixture_exit_receipt(ep,root,0)==EBUSY);slots[2].p_seg.p_cr3_phys_bits=0;
    assert(!memcmp(&saved,&exit_receipts[2],sizeof saved));
    assert(fixture_exit_receipt(ep,root,0)==OK&&exit_receipts[2].checked);
    assert(fixture_exit_receipt(ep,root,0)==OK); /* retry is harmless */
    assert(fixture_exit_receipt(ep,root+4096,1)==EBUSY&&exit_receipts[2].root==root);
    assert(fixture_exit_receipt(ep,root,1)==OK&&!exit_receipts[2].root&&!exit_receipts[2].checked);
    assert(fixture_exit_receipt(ep,root,1)==EBUSY); /* cannot replay */
    slots[2].p_endpoint=202;
    assert(native_exit_journal_reserve(2,ordinary_leaves,ordinary_roles,2)==OK);
    exit_receipts[2]=(struct native_exit_receipt){.endpoint=202,.root=root,.count=2};
    assert(fixture_exit_receipt(ep,root,0)==EBUSY); /* same root, different generation */
    assert(fixture_exit_receipt(202,root,0)==OK&&fixture_exit_receipt(202,root,1)==OK);
    for(size_t i=0;i<NATIVE_EXIT_JOURNAL_PAGES;++i)assert(!exit_journal_owner[i]);
    puts("PASS: actual kernel exit receipt requires VM, empty slot, exact generation/root and typed leaf inventory before checked acknowledgement");
    return 0;
}
C
${CC:-cc} -std=c17 -Wall -Wextra -Werror ${EXEC_RETIRE_TEST_CFLAGS:-} "$tmp/receipt.c" -o "$tmp/receipt"
"$tmp/receipt"
