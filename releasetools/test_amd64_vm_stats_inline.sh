#!/bin/sh
# Exercise the real VM_INFO implementation and its libsys caller against the
# production wire declarations, with only the memory accounting/IPC boundary
# replaced. This is a host fixture, not a native filesystem boot.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
{
    cat <<'C'
#include <assert.h>
#include <errno.h>
#include <stdint.h>
#include <stddef.h>
#include <string.h>
#define OK 0
#define VM_PAGE_SIZE 4096
#define MIN(a,b) ((a)<(b)?(a):(b))
#define __arraycount(a) (sizeof(a)/sizeof((a)[0]))
#define _ASSERT_MSG_SIZE(t) _Static_assert(sizeof(t)<=MINIX_IPC_PAYLOAD_BYTES, "IPC payload")
#define SELF (-1)
#define VM_PROC_NR 8
#define MAX_VRI_COUNT 4
typedef int endpoint_t;
typedef uintptr_t vir_bytes;
C
    grep -E '^#define (VMIW_[A-Z_]+|VM_INFO[[:space:]]|VM_RQ_BASE[[:space:]])' minix/include/minix/com.h
    sed -n '/^typedef struct {/,/^#endif \/\* _MINIX_IPC_PAYLOAD_H \*\//{ /^#endif \/\* _MINIX_IPC_PAYLOAD_H \*\//d; p; }' minix/include/minix/ipc_payload.h
    awk '/^typedef struct \{/ {s=""} {s=s $0 "\n"} /^} mess_lsys_vm_info;/ {printf "%s",s; exit}' minix/include/minix/ipc.h
    sed -n '/^struct vm_stats_info {/,/^};/p' minix/include/minix/vm.h
    cat <<'C'
typedef struct {
    endpoint_t m_source;
    int m_type;
    union {
        mess_lsys_vm_info m_lsys_vm_info;
        mess_u32 m_u32;
        mess_u64 m_u64;
    };
} message;
_Static_assert(sizeof(message)==MINIX_IPC_PAYLOAD_BYTES+8,"IPC envelope");
struct vm_usage_info { int n; };
struct vm_region_info { int n; };
struct vmproc { endpoint_t vm_endpoint; };
static struct vmproc vmproc[]={{42}};
static int total_pages=2048, copies, checks, fault, calls;
static int vm_isokendpt(endpoint_t ep, int *pr) {
    if (ep!=42) return EINVAL;
    *pr=0; return OK;
}
static void memstats(int *d,int *f,int *l) { *d=0; *f=1024; *l=512; }
static void get_stats_info(struct vm_stats_info *v) { v->vsi_cached=100; }
static void get_usage_info_kernel(struct vm_usage_info *v) { v->n=0; }
static void get_usage_info(struct vmproc *p,struct vm_usage_info *v) { (void)p; v->n=0; }
static int get_region_info(struct vmproc *p,struct vm_region_info *v,int n,vir_bytes *next) {
    (void)p; (void)v; (void)n; (void)next; return 0;
}
static int handle_memory_once(struct vmproc *p,vir_bytes ptr,vir_bytes n,int wr) {
    assert(p==vmproc && ptr && n && wr==1); checks++; return OK;
}
static int sys_datacopy(endpoint_t src,vir_bytes from,endpoint_t dst,vir_bytes to,vir_bytes n) {
    assert(src==SELF && dst==42); copies++; memcpy((void *)to,(void *)from,n); return OK;
}
C
    sed -n '/^int do_info(message \*m)$/,/^}$/p' minix/servers/vm/utility.c
    cat <<'C'
static int _taskcall(endpoint_t endpoint,int request,message *m) {
    assert(endpoint==VM_PROC_NR && request==VM_INFO);
    calls++;
    m->m_source=42;
    if(fault==1) return EIO;
    int r=do_info(m);
    if(r!=OK) return r;
#if MINIX_IPC_CONFIG_NATIVE_AMD64
    if(fault==2) m->m_u64.data[4]=2048;
    if(fault==3) m->m_u64.data[__arraycount(m->m_u64.data)-1]=1;
    if(fault==4) m->m_u64.data[0]=1;
#endif
    return r;
}
C
    sed -n '/^int vm_info_stats(struct vm_stats_info \*vsi)$/,/^}$/p' minix/lib/libsys/vm_info.c
    cat <<'C'
int main(void) {
    struct vm_stats_info v, old;
    memset(&v,0xa5,sizeof(v)); memcpy(&old,&v,sizeof(v));
    fault=1; assert(vm_info_stats(&v)==EIO && !memcmp(&v,&old,sizeof(v)));
    fault=0; assert(vm_info_stats(&v)==OK);
    assert(v.vsi_pagesize==4096 && v.vsi_total==2048 && v.vsi_free==1024 &&
        v.vsi_largest==512 && v.vsi_cached==100);
#if MINIX_IPC_CONFIG_NATIVE_AMD64
    assert(copies==0 && checks==0);
    for(fault=2;fault<=4;fault++) {
        memcpy(&v,&old,sizeof(v));
        assert(vm_info_stats(&v)==EIO && !memcmp(&v,&old,sizeof(v)));
    }
    fault=0;
    int prev=calls; assert(vm_info_stats(NULL)==EINVAL && calls==prev);
    message m;
    for(size_t i=1;i<__arraycount(m.m_u32.data);i++) {
        memset(&m,0,sizeof(m)); m.m_source=42;
        m.m_lsys_vm_info.what=VMIW_STATS_INLINE; m.m_u32.data[i]=1;
        assert(do_info(&m)==EINVAL);
    }
    memset(&m,0,sizeof(m)); m.m_source=43;
    m.m_lsys_vm_info.what=VMIW_STATS_INLINE;
    assert(do_info(&m)==EINVAL && copies==0 && checks==0);
    memset(&m,0,sizeof(m)); m.m_source=42;
    m.m_lsys_vm_info.what=VMIW_STATS; m.m_lsys_vm_info.ptr=&v;
    assert(do_info(&m)==OK);
#endif
    assert(copies==1 && checks==1);
    return 0;
}
C
} > "$work/test.c"
for p in 56 120; do
    for native in 0 1; do
        for sanitizer in plain ubsan; do
            flags=
            [ "$sanitizer" = plain ] || flags='-fsanitize=undefined -fno-sanitize-recover=all'
            "${CC:-cc}" -std=c11 -Wall -Wextra -Werror $flags \
                -DMINIX_IPC_PAYLOAD_BYTES="$p" -DMINIX_IPC_CONFIG_NATIVE_AMD64="$native" \
                "$work/test.c" -o "$work/test"
            "$work/test"
        done
        echo "PASS: VM_INFO stats IPC$p native=$native host fixture (plain and UBSan)"
    done
done
