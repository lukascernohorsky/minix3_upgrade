#!/bin/sh
# Test actual imported shell output routines with a deterministic ordinary
# short-write, I/O-error, interrupted-write and successful-write sequence.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
for name in flushall flushout xwrite finish_builtin_output; do
    awk -v n="$name" '$0 ~ "^" n "\\(" {print (n=="xwrite"||n=="finish_builtin_output"?"int":"void");p=1;c++} p {print} p&&/^}/ {p=0;exit} END{if(c!=1)exit 1}' "$root/bin/sh/output.c" > "$work/$name.h"
done
# Require the actual evaluator to consume the result before redirection pop.
grep -F 'exitstatus = finish_builtin_output(exitstatus);' "$root/bin/sh/eval.c" >/dev/null
cat > "$work/test.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#define __printflike(a,b)
#include "output.h"
static int mode,calls;
static ssize_t test_write(int fd,const void *data,size_t n){
    assert((fd==1||fd==2)&&data&&n);calls++;
    if(mode==1)return calls==1?2:0;
    if(mode==2){errno=EIO;return -1;}
    if(mode==3&&calls==1){errno=EINTR;return -1;}
    if(mode==4&&calls==1)return 2;
    return (ssize_t)n;
}
#define write test_write
#include "xwrite.h"
#undef write
struct output output,errout,memout;
#include "flushout.h"
#include "flushall.h"
#include "finish_builtin_output.h"
static char text[]="ordinary";
static void prepare(struct output *dest,int fd,int m){
    *dest=(struct output){text+8,0,text,8,fd,0};mode=m;calls=0;
}
int main(void){
    prepare(&output,1,1);flushout(&output);
    assert(output.flags&OUTPUT_ERR);assert(output.nextc==text&&output.nleft==8);
    assert(finish_builtin_output(0)==1&&!(output.flags&OUTPUT_ERR));
    prepare(&output,1,2);assert(finish_builtin_output(0)==1&&!(output.flags&OUTPUT_ERR));
    prepare(&output,1,2);assert(finish_builtin_output(7)==7&&!(output.flags&OUTPUT_ERR));
    prepare(&errout,2,2);assert(finish_builtin_output(0)==1&&!(errout.flags&OUTPUT_ERR));
    memout.flags=OUTPUT_ERR;assert(finish_builtin_output(0)==1&&!memout.flags);
    prepare(&output,1,3);assert(finish_builtin_output(0)==0&&calls==2);
    prepare(&output,1,4);assert(finish_builtin_output(0)==0&&calls==2);
    prepare(&output,1,0);assert(finish_builtin_output(0)==0&&calls==1);
    assert(finish_builtin_output(0)==0);
    puts("PASS: actual shell builtin output short-write and error status, retry and recovery");return 0;
}
C
case ${MINIX_SH_OUTPUT_SANITIZE:-0} in
 0) set --;; 1) set -- -fsanitize=undefined -fno-sanitize-recover=all;;
 2) set -- -fsanitize=address,undefined -fno-sanitize-recover=all;; *) exit 2;;
esac
"${CC:-cc}" -std=c17 -O1 -g -Wall -Wextra -Werror "$@" -I "$root/bin/sh" "$work/test.c" -o "$work/test"
"$work/test"
