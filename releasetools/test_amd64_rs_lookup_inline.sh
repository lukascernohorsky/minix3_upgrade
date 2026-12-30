#!/bin/sh
# Exercise the exact ordinary producer and receiver with an inert local
# service-name table; no live IPC, kernel memory copy or access changes.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' 0
trap 'exit 1' HUP INT TERM
cat >"$tmp/test.c" <<'C'
#include <assert.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <errno.h>
#include <string.h>
#undef EINVAL
#undef ESRCH
#define EINVAL (-22)
#define ESRCH (-3)
#define OK 0
#define MINIX_IPC_CONFIG_NATIVE_AMD64 1
#define RS_PROC_NR 2
#define RS_LOOKUP 0x708
typedef int32_t endpoint_t;
C
awk '$1=="#define" && ($2=="RS_MAX_LABEL_LEN" || $2=="RS_LOOKUP_INLINE_VERSION"){print}' "$root/minix/include/minix/rs.h" >>"$tmp/test.c"
# Use the actual payload declaration and native layout, not a reconstructed
# mock of the lookup bytes.
awk '
/^typedef struct \{/ {p=1; s=$0 "\n";next}
p {s=s $0 "\n"}
p && /^} mess_rs_req;/ {printf "%s",s; found++; p=0}
p && /^} / {p=0}
END{if(found!=1)exit 1}
' "$root/minix/include/minix/ipc.h" >>"$tmp/test.c"
cat >>"$tmp/test.c" <<'C'
_Static_assert(sizeof(mess_rs_req)==56,"compact payload");
_Static_assert(offsetof(mess_rs_req,inline_name)==36,"name uses reserved bytes");
typedef struct {
    endpoint_t m_source;
    int m_type;
    union { mess_rs_req m_rs_req; unsigned char payload[TEST_PAYLOAD]; };
} message;
_Static_assert(sizeof(message)==TEST_PAYLOAD+8,"message envelope");
struct rprocpub { endpoint_t endpoint; };
struct rproc { struct rprocpub *r_pub; };
static struct rprocpub pub={42};
static struct rproc record={&pub};
static unsigned requests, lookups;
static const char *registered_label="rs";
static struct rproc *lookup_slot_by_label(char *name)
{
    ++lookups;
    return !strcmp(name,registered_label) ? &record : NULL;
}
C
awk '/^int do_lookup\(m_ptr\)/ {p=1} p {print} p && /^}/ {p=0; found++} END{if(found!=1)exit 1}' "$root/minix/servers/rs/request.c" >>"$tmp/test.c"
cat >>"$tmp/test.c" <<'C'
static int _syscall(endpoint_t target,int op,message *m)
{
    assert(target==RS_PROC_NR && op==RS_LOOKUP);
    ++requests;
    assert(m->m_rs_req.subtype==RS_LOOKUP_INLINE_VERSION);
    assert(!m->m_rs_req.name && !m->m_rs_req.addr);
    assert(m->m_rs_req.name_len==(int)strlen(m->m_rs_req.inline_name)+1);
    int result=do_lookup(m);
    if(result<0){errno=-result;return -1;}
    return result;
}
C
awk '/^int minix_rs_lookup\(/ {p=1} p {print} p && /^}/ {p=0; found++} END{if(found!=1)exit 1}' "$root/minix/lib/libc/sys/minix_rs.c" >>"$tmp/test.c"
cat >>"$tmp/test.c" <<'C'
static message valid(void)
{
    message m={0};
    m.m_rs_req.subtype=RS_LOOKUP_INLINE_VERSION;
    m.m_rs_req.name_len=3;
    memcpy(m.m_rs_req.inline_name,"rs",3);
    return m;
}
int main(void)
{
    endpoint_t ep=-1;
    assert(!minix_rs_lookup("rs",&ep) && ep==42 && requests==1 && lookups==1);
    registered_label="vm";
    assert(!minix_rs_lookup("vm",&ep) && ep==42 && requests==2 && lookups==2);
    registered_label="0123456789abcde";
    assert(!minix_rs_lookup(registered_label,&ep) && requests==3 && lookups==3);
    ep=-1;
    assert(minix_rs_lookup("missing",&ep)==-1 && errno==3 && ep==-1 && requests==4);
    assert(minix_rs_lookup("0123456789abcdef",&ep)==-1 && errno==3 && ep==-1 && requests==4);
    assert(minix_rs_lookup("",&ep)==-1 && errno==22 && requests==4);
    assert(minix_rs_lookup(NULL,&ep)==-1 && errno==22 && requests==4);
    assert(minix_rs_lookup("rs",NULL)==-1 && errno==22 && requests==4);
    char long_label[100];memset(long_label,'a',99);long_label[99]=0;
    assert(minix_rs_lookup(long_label,&ep)==-1 && errno==22 && requests==4);
    registered_label="rs";
    unsigned before=lookups;
    message m=valid();
    assert(do_lookup(&m)==OK && m.m_rs_req.endpoint==42 && lookups==before+1);
    before=lookups;
    for(int len=-1;len<=17;++len){
        if(len==3)continue;
        m=valid();m.m_rs_req.name_len=len;
        if(len>=2 && len<=16)m.m_rs_req.inline_name[len-1]='x';
        assert(do_lookup(&m)==EINVAL && lookups==before);
    }
    m=valid();m.m_rs_req.subtype=0;assert(do_lookup(&m)==EINVAL);
    m=valid();m.m_rs_req.name="rs";assert(do_lookup(&m)==EINVAL);
    m=valid();m.m_rs_req.addr=&m;assert(do_lookup(&m)==EINVAL);
    m=valid();m.m_rs_req.inline_name[1]=0;assert(do_lookup(&m)==EINVAL);
    m=valid();m.m_rs_req.inline_name[2]='x';assert(do_lookup(&m)==EINVAL);
    assert(lookups==before);
    puts("PASS: actual inline lookup producer/receiver, repeated names and bounds");
    return 0;
}
C
for payload in 56 120; do
    ${CC:-cc} ${RS_LOOKUP_TEST_CFLAGS:-} -DTEST_PAYLOAD="$payload" -std=c17 -Wall -Wextra -Werror "$tmp/test.c" -o "$tmp/test"
    "$tmp/test"
done
