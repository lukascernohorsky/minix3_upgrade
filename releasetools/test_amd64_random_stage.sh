#!/bin/sh
# Production declarations and ordinary fail-closed read contract.
# MAKEDEV -m is a print-only inventory; no devices/services are created.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
cd "$work"
sh "$root/minix/commands/MAKEDEV/MAKEDEV.sh" -m random > actual
cat > expected <<'EOF'
./dev/random type=char uname=root gname=wheel mode=644 device=native,16,0
./dev/urandom type=char uname=root gname=wheel mode=644 device=native,16,0
EOF
cmp expected actual
sh "$root/minix/commands/MAKEDEV/MAKEDEV.sh" -m -r > reduced
if grep -Eq '^\./dev/(u?random) ' reduced; then exit 1; fi
printf 'service random\n{\n};\n\n' > expected.conf
cmp expected.conf "$root/minix/drivers/system/random/random.conf"
grep -Eq '^#define[[:space:]]+RANDOM_MAJOR[[:space:]]+16([[:space:]]|$)' "$root/minix/include/minix/dmap.h"
src="$root/minix/drivers/system/random/main.c"
awk '/^static ssize_t r_read\(devminor_t minor, u64_t UNUSED\(position\),/ {p=1;n++} p {print} p&&/^}/ {p=0;exit} END {if(n!=1)exit 1}' "$src" > read.h
cat > test.c <<'C'
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/types.h>
#define UNUSED(x) x __attribute__((unused))
#define MIN(a,b) ((a)<(b)?(a):(b))
#define RANDOM_DEV 0
#define RANDOM_BUF_SIZE 1024
/* Match ordinary negative system error conventions in the driver. */
#define OK 0
#define EIO (-5)
#define EAGAIN (-11)
typedef unsigned devminor_t;
typedef uint64_t u64_t;
typedef int endpoint_t,cp_grant_id_t,cdev_id_t;
typedef uintptr_t vir_bytes;
static char random_buf[RANDOM_BUF_SIZE];
static void *explicit_memset(void *p,int c,size_t n){volatile unsigned char *v=p;for(size_t i=0;i<n;++i)v[i]=(unsigned char)c;return p;}
static int seeded,fail_copy;
static unsigned draws,copies;
static size_t received;
static char destination[2050];
static int random_isseeded(void){return seeded;}
/* Inert fixture bytes only. No generator/driver runs and no entropy claim. */
static void random_getbytes(char *buf,size_t n){assert(buf==random_buf&&n&&n<=sizeof(random_buf));draws++;memset(buf,0x55,n);}
static int sys_safecopyto(endpoint_t e,cp_grant_id_t g,size_t off,vir_bytes p,size_t n){
    assert(e==42&&g==7&&p==(vir_bytes)random_buf&&off==received&&off+n<=sizeof(destination));copies++;
    if(fail_copy&&copies==2)return EIO;
    memcpy(destination+off,(char*)p,n);received+=n;return OK;
}
#include "read.h"
int main(void){
    assert(r_read(1,0,42,7,32,0,0)==EIO&&!draws&&!copies);
    assert(r_read(0,0,42,7,32,0,0)==EAGAIN&&!draws&&!copies);
    seeded=1;assert(r_read(0,0,42,7,0,0,0)==0&&!draws&&!copies);
    assert(r_read(0,0,42,7,sizeof(destination),0,0)==(ssize_t)sizeof(destination));
    assert(draws==3&&copies==3&&received==sizeof(destination));
    for(size_t i=0;i<sizeof(random_buf);i++)assert(!random_buf[i]);
    for(size_t i=0;i<sizeof(destination);i++)assert(destination[i]==0x55);
    draws=copies=0;received=0;fail_copy=1;
    assert(r_read(0,0,42,7,sizeof(destination),0,0)==EIO);
    assert(draws==2&&copies==2&&received==1024);
    for(size_t i=0;i<sizeof(random_buf);i++)assert(!random_buf[i]);
    puts("PASS: actual random read refuses unseeded and invalid minor; bounded ordinary copy contract");
    return 0;
}
C
case ${MINIX_RANDOM_STAGE_SANITIZE:-0} in
 0) set --;; 1) set -- -fsanitize=undefined -fno-sanitize-recover=all;;
 2) set -- -fsanitize=address,undefined -fno-sanitize-recover=all;; *) exit 2;;
esac
"${CC:-cc}" -std=c17 -O1 -g -Wall -Wextra -Werror "$@" test.c -o test
./test
echo 'PASS: existing random configuration and canonical root-owned device declarations (print only)'
