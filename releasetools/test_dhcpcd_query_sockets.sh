#!/bin/sh
# Validate the actual selection and checked initialization with inert descriptors.
# No network or process listener is opened by this host fixture.
set -eu
cd "$(dirname "$0")/.."
src=external/bsd/dhcpcd/dist/if.c
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
# Compile the actual function bodies, not a second implementation.
awk '/^if_openquerysockets\(/ { print "static int"; emit=1 }
     /^if_opensockets\(/ { print "int"; emit=1 }
     emit {print; if ($0 == "}") emit=0}' "$src" > "$work/query.inc"
awk '/if \(\(ctx->options & DHCPCD_DUMPLEASE\) &&/ {emit=1}
     emit && /if \(if_vimaster\(ctx, p\)/ {exit}
     emit {print}' "$src" > "$work/discover.inc"
test -s "$work/query.inc"; test -s "$work/discover.inc"
# Preserve matching, driver initialization guard and active-address check.
awk '/if \(!dev_initialized\(ctx, p\)\)/ {matched=NR}
     /if \(\(ctx->options & DHCPCD_DUMPLEASE\) &&/ {query=NR}
     /if \(if_vimaster\(ctx, p\)/ {vimaster=NR}
     /ioctl\(ctx->pf_link_fd, SIOCGLIFADDR/ {active=NR}
     END {exit !(matched && matched<query && query<vimaster && vimaster<active)}' "$src"
grep -Fq '!(iflr.flags & IFLR_ACTIVE)' "$src"
grep -Fq 'if (!(ctx->options & (DHCPCD_DUMPLEASE | DHCPCD_TEST)))' "$src"
cat > "$work/test.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <stddef.h>
#define INET6 1
#define BSD 1
#define IFLR_ACTIVE 1
#define PF_INET 2
#define PF_INET6 24
#define PF_LINK 18
#define SOCK_DGRAM 2
#define O_CLOEXEC 1
#define DHCPCD_DUMPLEASE 1
struct dhcpcd_ctx { int link_fd, pf_inet_fd, pf_inet6_fd, pf_link_fd, options; };
static int calls, trace[8], fail_at, cleaned;
static int record(int kind) {
    trace[calls++] = kind;
    if (calls == fail_at) { errno = ENODEV; return -1; }
    return calls + 100;
}
static int xsocket(int family, int type, int protocol, int flags) {
    assert(type == SOCK_DGRAM && protocol == 0 && flags == O_CLOEXEC);
    return record(family);
}
static int if_openlinksocket(void) { return record(99); }
#include "query.inc"
static void freeifaddrs(void *p) { assert(p); ++cleaned; errno=EINVAL; }
static void free_mock(void *p) { assert(p); ++cleaned; errno=EINVAL; }
#define free free_mock
/* An unmatched explicit filename never reaches interface queries. */
static void *discover(struct dhcpcd_ctx *ctx, int matched) {
    void *ifs = ctx, *ifaddrs = ctx;
    if (!matched) return ifs;
#include "discover.inc"
    return ifs;
}
#undef free
static struct dhcpcd_ctx fresh(int options) {
    calls=fail_at=cleaned=0;
    return (struct dhcpcd_ctx){-1,-1,-1,-1,options};
}
int main(void) {
    struct dhcpcd_ctx ctx = fresh(DHCPCD_DUMPLEASE);
    assert(discover(&ctx,0) && !calls && !cleaned);
    assert(discover(&ctx,1) && calls==3 && !cleaned);
    assert(trace[0]==PF_INET && trace[1]==PF_INET6 && trace[2]==PF_LINK && ctx.link_fd==-1);
    assert(ctx.pf_inet_fd>0 && ctx.pf_inet6_fd>0 && ctx.pf_link_fd>0);
    assert(discover(&ctx,1) && calls==3);
    for (int n=1;n<=3;++n) {
        ctx=fresh(DHCPCD_DUMPLEASE); fail_at=n;
        assert(!discover(&ctx,1) && calls==n && cleaned==2 && errno==ENODEV);
        assert(ctx.link_fd==-1);
    }
    ctx=fresh(0);
    assert(if_opensockets(&ctx)==0 && calls==4);
    assert(trace[0]==99 && trace[1]==PF_INET && trace[2]==PF_INET6 && trace[3]==PF_LINK);
    assert(discover(&ctx,1) && calls==4);
    for (int n=1;n<=4;++n) {
        ctx=fresh(0); fail_at=n;
        assert(if_opensockets(&ctx)==-1 && calls==n && errno==ENODEV);
    }
    return 0;
}
C
case ${DHCPCD_QUERY_UBSAN:-0} in
  0) set --;;
  1) set -- -fsanitize=undefined -fno-sanitize-recover=all;;
  *) exit 2;;
esac
"${CC:-cc}" -std=c99 -O2 -Wall -Wextra -Werror -pedantic "$@" "$work/test.c" -o "$work/test"
"$work/test"
echo 'PASS: dhcpcd matched-interface query initialization, file fallback, normal daemon ordering and query failures (no sockets)'
