#!/bin/sh
# Actual archive fixture diagnostics against ordinary disposable files.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
awk '/^restore_probe_failure\(\)/ {p=1;n++} p{print} p&&/^}$/{p=0;exit} END{if(n!=1)exit 1}' "$root/releasetools/amd64_transfer/archiveqa.sh" > "$work/fragment"
. "$work/fragment"
cd "$work"
check()
{
    if restore_probe_failure; then exit 1; fi
    test "$reason" = "$1"
    grep -F "\"ARCHIVEQA_CAUSE_$1\"" "$root/releasetools/amd64_transfer/login_reexec_probe.c" >/dev/null
}
check RESTORE_PROBE_CREATE_ABSENT
( set -C; true > meta-probe )
test -f meta-probe
test ! -s meta-probe
check RESTORE_PROBE_EMPTY
if ( set -C; true > meta-probe ) 2>/dev/null; then exit 1; fi
test ! -s meta-probe
printf '%s' ordinary > meta-probe
check RESTORE_PROBE_PARTIAL
printf '%029d' 0 > meta-probe
check RESTORE_PROBE_STATUS_CONTENT
printf '%s\n' 'MINIX native archive fixture' > meta-probe
check RESTORE_PROBE_STATUS_BYTES
( wc() { return 1; }; check RESTORE_PROBE_COUNT )
( cat() { return 1; }; check RESTORE_PROBE_STATUS_CONTENT )
echo 'PASS: actual restore probe classifier, no-clobber creation/refusal and fixed failure receipts'
