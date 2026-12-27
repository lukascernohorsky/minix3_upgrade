#!/bin/sh
# Actual production native VM core with a host-owned allocator. Never activates
# a page table or executes privileged instructions.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
ulimit -c 0
path=minix/servers/vm/arch/x86_64
compile()
{
    "${CC:-cc}" -m64 -std=c17 -O2 -Wall -Wextra -Werror -Wconversion \
        -Wshadow -Wstrict-prototypes -Wmissing-prototypes "$@"
}
compile -fno-pie -no-pie -fsanitize=address,undefined -fno-sanitize-recover=all \
    -I "$path" "$path/pt64_core.c" releasetools/test_amd64_vm_pt64.c -o "$work/client"
# The fixture uses a static page pool only, not heap allocations.
ASAN_OPTIONS=detect_leaks=0
export ASAN_OPTIONS
"$work/client" > "$work/result"
cat "$work/result"
[ "$(grep -c '^PASS: ' "$work/result")" -eq 8 ]
# Two disposable mutations: narrow the physical frame and skip rollback.
# Both must be rejected by the same compiled test, never by compiler failure.
[ "$(grep -Fc '*path.slot[PT64_LEVELS - 1] = phys | leaf_flags(prot);' "$path/pt64_core.c")" -eq 1 ]
[ "$(grep -Fc 'pt->ops.release(pt->opaque, &path.page[--path.count]);' "$path/pt64_core.c")" -eq 1 ]
sed 's/\*path.slot\[PT64_LEVELS - 1\] = phys | leaf_flags(prot);/*path.slot[PT64_LEVELS - 1] = (uint32_t)phys | leaf_flags(prot);/' "$path/pt64_core.c" > "$work/narrow.c"
sed 's/pt->ops.release(pt->opaque, \&path.page\[--path.count\]);/--path.count;/' "$path/pt64_core.c" > "$work/no-rollback.c"
for mutant in narrow no-rollback; do
    cmp -s "$path/pt64_core.c" "$work/$mutant.c" && exit 1
    compile -I "$path" "$work/$mutant.c" releasetools/test_amd64_vm_pt64.c -o "$work/$mutant"
    rc=0
    "$work/$mutant" > "$work/$mutant.log" 2>&1 || rc=$?
    [ "$rc" -ne 0 ] && grep -q 'Assertion.*failed' "$work/$mutant.log"
    echo "PASS: actual pt64 fixture rejects disposable $mutant negative control"
done
