#!/bin/sh
# Host-only regression: exercise the real ordinary baseline and confstr
# probe, then controlled compiler-command failures. No libc stub or symbol.
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
probe="$here/probe-gmake-confstr.sh"
[ "$(sh "$probe")" = yes ]
work=$(mktemp -d "${TMPDIR:-/tmp}/gmake-probe-test.XXXXXX")
trap 'rm -rf "$work"' 0
trap 'exit 1' 1 2 15
realcc=$(command -v cc)
cat > "$work/cc" <<'SH'
#!/bin/sh
case "$GMAKE_PROBE_TEST" in
    missing-link)
        if [ "$1" = probe-confstr.o ]; then
            printf '%s\n' 'test-only unavailable confstr link' >&2
            exit 1
        fi
        ;;
    broken-baseline) exit 1;;
    *) exit 2;;
esac
exec "$GMAKE_REAL_CC" "$@"
SH
chmod +x "$work/cc"
result=$(PATH="$work:$PATH" GMAKE_REAL_CC="$realcc" GMAKE_PROBE_TEST=missing-link sh "$probe" 2> "$work/link.log")
[ "$result" = no ]
grep -qx 'GMAKE_FORK_EXEC_BASELINE_OK' "$work/link.log"
grep -qx 'GMAKE_CONFSTR_UNAVAILABLE link (upstream fork/exec fallback)' "$work/link.log"
if PATH="$work:$PATH" GMAKE_REAL_CC="$realcc" GMAKE_PROBE_TEST=broken-baseline sh "$probe" > "$work/base.out" 2> "$work/base.log"; then
    echo 'broken fork/exec baseline incorrectly accepted' >&2
    exit 1
fi
[ ! -s "$work/base.out" ]
printf '%s\n' 'GMAKE_CONFSTR_PROBE_HOST_PASS (real API, controlled optional link failure, broken baseline refusal)'
