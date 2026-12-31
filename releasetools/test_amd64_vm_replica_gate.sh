#!/bin/sh
# The ordinary native build must refuse the optional VM-replica operation
# before accessing either VM slot or any page-table ownership metadata.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cat > "$work/test.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <stdio.h>
#include <string.h>
struct vmproc { unsigned char guard[64]; };
C
awk '/^static int rs_memctl_make_vm_instance\(/ {p=1} p{print} p&&/^}/{p=0;n++} END{if(n!=1)exit 1}' minix/servers/vm/rs.c >> "$work/test.c"
cat >> "$work/test.c" <<'C'
int main(void)
{
  struct vmproc live, saved;
  memset(&live, 0x7c, sizeof(live)); saved=live;
  assert(rs_memctl_make_vm_instance(&live)==ENOTSUP);
  assert(memcmp(&live,&saved,sizeof(live))==0);
  assert(rs_memctl_make_vm_instance(NULL)==ENOTSUP);
  puts("PASS: ordinary AMD64 VM refuses unsupported replica before changing any ownership");
}
C
"${CC:-cc}" -m64 -std=c17 -Wall -Wextra -Werror "$work/test.c" -o "$work/test"
"$work/test"
