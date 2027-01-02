#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
awk '/^ping_trace\(const char \*stage, int value, int error\)/ {print "static void"; emit=1} emit {print} emit && /^}$/ {n++;emit=0} END {if(n!=1)exit 1}' sbin/ping/ping.c > "$work/trace.h"
cat > "$work/test.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <stdio.h>
#define F_VERBOSE 1
static int pingflags;
#include "trace.h"
int main(void) {
    errno=EINTR;
    for(int i=0;i<30;i++) ping_trace("quiet",i,0);
    assert(errno==EINTR);
    pingflags=F_VERBOSE;
    for(int i=0;i<30;i++){errno=EAGAIN;ping_trace("poll-result",i,EAGAIN);assert(errno==EAGAIN);}
    return 0;
}
C
case ${PING_TRACE_UBSAN:-0} in
  0) set --;;
  1) set -- -fsanitize=undefined -fno-sanitize-recover=all;;
  *) exit 2;;
esac
"${CC:-cc}" -std=c99 -Wall -Wextra -Werror -O2 "$@" "$work/test.c" -o "$work/test"
"$work/test" 2> "$work/actual"
# EAGAIN is platform-dependent; validate its real numeric spelling separately.
awk 'BEGIN{n=0} {if($1!="MINIX" || $2!="ping:" || $3!="poll-result" || $4!=("value=" n) || $5 !~ /^error=[0-9]+$/ || NF!=5)exit 1;n++} END{if(n!=24)exit 1}' "$work/actual"
echo 'PASS: verbose socket diagnostics bounded at 24 records, quiet and errno preservation'
