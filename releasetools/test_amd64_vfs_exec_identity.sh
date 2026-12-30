#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
cat > "$work/test.c" <<'C'
#include <assert.h>
#include <stdio.h>
#include <stddef.h>
struct exec_info { int allow_setuid; unsigned new_uid,new_gid; };
struct fproc { unsigned fp_realuid,fp_effuid,fp_realgid,fp_effgid; };
static int
C
awk '/^native_exec_identity_unchanged\(/{p=1} p{print} p&&/^}$/{found=1;exit} END{if(!found)exit 1}' "$root/minix/servers/vfs/exec.c" >> "$work/test.c"
cat >> "$work/test.c" <<'C'
int main(void)
{
    unsigned n=0;
    for (unsigned real=0;real<3;real++) for (unsigned eff=0;eff<3;eff++)
    for (unsigned rg=0;rg<3;rg++) for (unsigned eg=0;eg<3;eg++)
    for (unsigned uid=0;uid<3;uid++) for (unsigned gid=0;gid<3;gid++)
    for (int mark=-1;mark<=2;mark++) {
        struct fproc p={real,eff,rg,eg};
        struct exec_info a={mark,uid,gid};
        int expected=!mark || (mark==1&&uid==eff&&gid==eg&&real==eff&&rg==eg);
        assert(native_exec_identity_unchanged(&a,&p)==expected);
        ++n;
    }
    assert(!native_exec_identity_unchanged(NULL,NULL));
    printf("PASS: actual VFS identity gate %u combinations, no ID transition\n",n);
}
C
${CC:-cc} -std=c17 -Wall -Wextra -Werror ${TEST_CFLAGS:-} "$work/test.c" -o "$work/test"
"$work/test"
