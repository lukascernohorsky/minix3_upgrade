#!/bin/sh
# Host-only regression: the real ordinary file probe, followed by controlled
# compiler-command failures. No libc symbols are supplied or replaced.
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
probe="$here/probe-pkgconf-readlink.sh"
[ "$(sh "$probe")" = yes ]
work=$(mktemp -d "${TMPDIR:-/tmp}/pkgconf-probe-test.XXXXXX")
trap 'rm -rf "$work"' 0
trap 'exit 1' 1 2 15
realcc=$(command -v cc)
cat > "$work/cc" <<'SH'
#!/bin/sh
case "$PKGCONF_PROBE_TEST" in
    missing-link)
        if [ "$1" = probe-at.o ]; then
            printf '%s\n' 'test-only unavailable readlinkat link' >&2
            exit 1
        fi
        ;;
    broken-baseline) exit 1;;
    *) exit 2;;
esac
exec "$PKGCONF_REAL_CC" "$@"
SH
chmod +x "$work/cc"
# The ordinary baseline still compiles and runs, the actual readlinkat
# object compiles, and only its final link command is refused by the fixture.
result=$(PATH="$work:$PATH" PKGCONF_REAL_CC="$realcc" PKGCONF_PROBE_TEST=missing-link sh "$probe" 2> "$work/link.log")
[ "$result" = no ]
grep -qx 'PKGCONF_READLINK_BASELINE_OK' "$work/link.log"
grep -qx 'PKGCONF_READLINKAT_UNAVAILABLE link (upstream readlink fallback)' "$work/link.log"
# A broken baseline must not pretend that only the optional API is missing.
if PATH="$work:$PATH" PKGCONF_REAL_CC="$realcc" PKGCONF_PROBE_TEST=broken-baseline sh "$probe" > "$work/base.out" 2> "$work/base.log"; then
    echo 'broken baseline incorrectly accepted' >&2
    exit 1
fi
[ ! -s "$work/base.out" ]
printf '%s\n' 'PKGCONF_API_PROBE_HOST_PASS (real API, controlled optional link failure, broken baseline refusal)'
