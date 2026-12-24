#!/bin/sh
# Local command fixtures only: no sudo, network, package installation,
# or actual firmware is involved in this test of preparation control flow.
set -eu
cd "$(dirname "$0")/.."
prepare="$PWD/releasetools/prepare_amd64_qemu.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
mkdir "$work/bin" "$work/fw"
export PATH="$work/bin:$PATH" FIXTURE="$work"

cat > "$work/bin/dpkg-query" <<'MOCK'
#!/bin/sh
case "$*" in
    *Status-Status*) if [ -f "$FIXTURE/installed" ]; then printf installed; else printf not-installed; fi;;
    *) echo 'fixture package versions';;
esac
MOCK
cat > "$work/bin/qemu-system-x86_64" <<'MOCK'
#!/bin/sh
[ "$*" = --version ] && echo 'fixture QEMU'
MOCK
cat > "$work/bin/timeout" <<'MOCK'
#!/bin/sh
printf 'timeout %s %s\n' "$1" "$2" >> "$FIXTURE/calls"
shift 2
exec "$@"
MOCK
cat > "$work/bin/sudo" <<'MOCK'
#!/bin/sh
[ "$1" = apt-get ] || exit 99
shift
case " $* " in
    *" update "*) echo update >> "$FIXTURE/calls"; [ "${FAIL_STEP:-}" != update ];;
    *" --download-only "*) echo download >> "$FIXTURE/calls"; [ "${FAIL_STEP:-}" != download ];;
    *" --no-download "*)
        echo install >> "$FIXTURE/calls"
        touch "$FIXTURE/installed"
        if [ "${FAIL_STEP:-}" != firmware ]; then
            echo code > "$FIXTURE/fw/OVMF_CODE_4M.fd"
            echo vars > "$FIXTURE/fw/OVMF_VARS_4M.fd"
        fi
        ;;
    *) exit 99;;
esac
MOCK
chmod +x "$work/bin/"*
reset()
{
    rm -f "$work/installed" "$work/fw/"*.fd "$work/calls"
    : > "$work/calls"
}
run()
{
    FAIL_STEP=${1:-} sh "$prepare" "$work/fw" > "$work/out" 2>&1
}
assert_calls()
{
    actual=$(cat "$work/calls")
    [ "$actual" = "$1" ] || { cat "$work/calls" >&2; exit 1; }
}
complete='timeout --kill-after=5s 45s
update
timeout --kill-after=5s 65s
download
install'

reset
touch "$work/installed"
echo code > "$work/fw/OVMF_CODE_4M.fd"
echo vars > "$work/fw/OVMF_VARS_4M.fd"
run
assert_calls ''
grep -q 'Using verified installed' "$work/out"
reset
run
assert_calls "$complete"
reset
touch "$work/installed"
echo code > "$work/fw/OVMF_CODE_4M.fd"
run
assert_calls "$complete"
reset
if run update; then exit 1; fi
assert_calls 'timeout --kill-after=5s 45s
update'
reset
if run download; then exit 1; fi
assert_calls 'timeout --kill-after=5s 45s
update
timeout --kill-after=5s 65s
download'
reset
if run firmware; then exit 1; fi
assert_calls "$complete"
grep -q 'prerequisites unavailable after preparation' "$work/out"
echo 'PASS: six QEMU/OVMF preparation control-flow fixtures'
