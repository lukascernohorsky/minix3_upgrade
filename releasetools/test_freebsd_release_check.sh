#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
check() { sh releasetools/check_freebsd_release.sh "$@" >/dev/null 2>&1; }
for good in 15.2-RELEASE 15.2-RELEASE-p7 15.3-RELEASE 16.0-RELEASE 16.1-RELEASE-p2; do
    check "$good" "$good"
done
for bad in 14.5-RELEASE 15.0-RELEASE 15.1-RELEASE-p99 15.2-STABLE 15.2-CURRENT 15.2-RC1 15.2-BETA1 15.2 15.02-RELEASE ''; do
    if check "$bad" 15.2-RELEASE || check 15.2-RELEASE "$bad"; then
        echo "Unexpected acceptance: $bad" >&2; exit 1
    fi
done
echo 'PASS: FreeBSD RELEASE baseline accepts patches/later releases and rejects old or prerelease kernel/userland'
# Actual native gate command path with inert version-command fixtures:
# a plausible string from a failing command must not qualify a host.
root=$PWD
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
mkdir "$work/bin"
cat > "$work/bin/uname" <<'STUB'
#!/bin/sh
[ "$#" -eq 1 ] && [ "$1" = -s ] || exit 99
printf '%s\n' "$MODEL_OS"
exit "$MODEL_UNAME_STATUS"
STUB
cat > "$work/bin/freebsd-version" <<'STUB'
#!/bin/sh
[ "$#" -eq 1 ] || exit 99
printf '%s\n' "$1" >> "$MODEL_LOG"
case "$1" in
    -r) printf '%s\n' "$MODEL_KERNEL"; exit "$MODEL_KERNEL_STATUS";;
    -u) printf '%s\n' "$MODEL_USERLAND"; exit "$MODEL_USERLAND_STATUS";;
    *) exit 99;;
esac
STUB
chmod +x "$work/bin/"*
PATH="$work/bin:$PATH"; MODEL_LOG="$work/log"
MODEL_OS=FreeBSD MODEL_UNAME_STATUS=0
MODEL_KERNEL=15.2-RELEASE MODEL_KERNEL_STATUS=0
MODEL_USERLAND=15.2-RELEASE-p1 MODEL_USERLAND_STATUS=0
export PATH MODEL_LOG MODEL_OS MODEL_UNAME_STATUS MODEL_KERNEL MODEL_KERNEL_STATUS MODEL_USERLAND MODEL_USERLAND_STATUS
model()
{
    : > "$MODEL_LOG"
    result=0
    sh "$root/releasetools/check_freebsd_release.sh" --native-host > "$work/out" 2>&1 || result=$?
    [ "$result" -eq "$1" ] || { cat "$work/out" >&2; exit 1; }
}
model 0
printf '%s\n' -r -u > "$work/both"; cmp "$MODEL_LOG" "$work/both"
MODEL_KERNEL_STATUS=9
model 2
printf '%s\n' -r > "$work/first"; cmp "$MODEL_LOG" "$work/first"
MODEL_KERNEL_STATUS=0 MODEL_USERLAND_STATUS=8
model 2; cmp "$MODEL_LOG" "$work/both"
MODEL_USERLAND_STATUS=0 MODEL_OS=Linux
model 2; test ! -s "$MODEL_LOG"
MODEL_OS=FreeBSD MODEL_UNAME_STATUS=7
model 2; test ! -s "$MODEL_LOG"
MODEL_UNAME_STATUS=0 MODEL_USERLAND=15.1-RELEASE-p99
model 2
MODEL_USERLAND='15.2-RELEASE
unexpected extra output'
model 2
echo 'PASS: actual native host gate rejects failed version commands, wrong host and malformed output (model only)'
