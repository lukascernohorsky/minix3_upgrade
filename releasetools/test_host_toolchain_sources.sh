#!/bin/sh
# Exercise real stage ordering with inert tool fixtures. No network, target
# compiler, source extraction or actual FreeBSD/Debian build is performed.
set -eu
cd "$(dirname "$0")/.."; root=$PWD
. "$root/releasetools/host_toolchain_sources.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
mkdir "$work/tools" "$work/stubs"
real_sha=$(command -v sha256sum || :)
export real_sha
cat > "$work/tools/curl" <<'STUB'
#!/bin/sh
while [ "$#" -gt 1 ]; do
    if [ "$1" = -o ]; then shift; target=$1; break; fi
    shift
done
printf 'curl:%s\n' "${target##*/}" >> "$MODEL_LOG"
printf '%s\n' 'inert archive material' > "$target"
exit "$MODEL_CURL_STATUS"
STUB
cat > "$work/tools/sha256sum" <<'STUB'
#!/bin/sh
case "$1" in
    *binutils*) hash=fe914e56fed7a9ec2eb45274b1f2e14b0d8b4f41906a5194eac6883cfe5c1097;;
    *texinfo*) hash=f6bb61fb9c1d6a65523c786a4a74ab61e455420469e09a86929f2d403d9a21bb;;
    *) exit 99;;
esac
printf 'sha:%s\n' "${1##*/}" >> "$MODEL_LOG"
if [ "$MODEL_SHA_MODE" = real ]; then exec "$real_sha" "$1"; fi
printf '%s  %s\n' "$hash" "$1"
exit "$MODEL_SHA_STATUS"
STUB
cat > "$work/tools/sha256" <<'STUB'
#!/bin/sh
[ "$#" -eq 2 ] && [ "$1" = -q ] || exit 99
case "$2" in
    *binutils*) hash=fe914e56fed7a9ec2eb45274b1f2e14b0d8b4f41906a5194eac6883cfe5c1097;;
    *texinfo*) hash=f6bb61fb9c1d6a65523c786a4a74ab61e455420469e09a86929f2d403d9a21bb;;
    *) exit 99;;
esac
printf 'sha:%s\n' "${2##*/}" >> "$MODEL_LOG"
printf '%s\n' "$hash"
exit "$MODEL_SHA_STATUS"
STUB
cat > "$work/stubs/binutils.sh" <<'STUB'
#!/bin/sh
printf '%s\n' binutils >> "$MODEL_LOG"
[ "$MODEL_FETCH_STATUS" -eq 0 ] || exit 7
cd "$(dirname "$0")"
if [ ! -d dist ]; then
    test -s binutils-2.23.2.tar.bz2 || exit 1
    mkdir dist
fi
STUB
cat > "$work/stubs/texinfo.sh" <<'STUB'
#!/bin/sh
printf '%s\n' texinfo >> "$MODEL_LOG"
cd "$(dirname "$0")"
test -s texinfo-4.8.tar.bz2 || exit 1
mkdir -p texinfo/info texinfo/lib
for f in info/makedoc.c lib/xexit.c lib/xmalloc.c lib/xstrdup.c; do
    printf '%s\n' fixture > "texinfo/$f"
done
STUB
chmod +x "$work/tools/"*
PATH="$work/tools:$PATH"; export PATH
host_build()
{
    [ "$#" -eq 1 ] && [ "$1" = tools ] || return 99
    printf '%s\n' tools >> "$MODEL_LOG"
}
fixture()
{
    cd "$work"
    mkdir "$1"
    cd "$1"
    mkdir -p external/gpl3/binutils gnu/dist temp
    cp "$work/stubs/binutils.sh" external/gpl3/binutils/fetch.sh
    cp "$work/stubs/texinfo.sh" gnu/dist/fetch.sh
    MODEL_LOG="$PWD/log"; : > "$MODEL_LOG"
    MODEL_CURL_STATUS=0 MODEL_SHA_STATUS=0 MODEL_FETCH_STATUS=0 MODEL_SHA_MODE=model
    export MODEL_LOG MODEL_CURL_STATUS MODEL_SHA_STATUS MODEL_FETCH_STATUS MODEL_SHA_MODE
}
reject()
{
    if minix_host_build_tools "$1" "$PWD/temp" > "$PWD/out" 2>&1 ||
        grep -Fx tools "$MODEL_LOG" >/dev/null; then
        echo 'Unexpectedly began tools after a failed source stage' >&2
        cat "$PWD/out" "$MODEL_LOG" >&2; exit 1
    fi
}
for host in debian freebsd; do
    fixture "clean-$host"
    minix_host_build_tools "$host" "$PWD/temp"
    cat > "$PWD/expected" <<'LOG'
curl:binutils-2.23.2.tar.bz2
sha:binutils-2.23.2.tar.bz2
sha:binutils-2.23.2.tar.bz2
binutils
curl:texinfo-4.8.tar.bz2
sha:texinfo-4.8.tar.bz2
sha:texinfo-4.8.tar.bz2
texinfo
tools
LOG
    cmp "$PWD/expected" "$MODEL_LOG"
    : > "$MODEL_LOG"
    minix_host_build_tools "$host" "$PWD/temp"
    printf '%s\n' binutils tools > "$PWD/expected"
    cmp "$PWD/expected" "$MODEL_LOG"
done
fixture wrong-digest
printf '%s\n' bad > external/gpl3/binutils/binutils-2.23.2.tar.bz2
if [ -n "$real_sha" ]; then
    MODEL_SHA_MODE=real
    reject debian
    test ! -d external/gpl3/binutils/dist
fi
fixture failed-sha
MODEL_SHA_STATUS=9
reject freebsd
test ! -e external/gpl3/binutils/binutils-2.23.2.tar.bz2
test ! -d external/gpl3/binutils/dist
fixture failed-fetch
MODEL_CURL_STATUS=9
reject debian
test ! -e external/gpl3/binutils/binutils-2.23.2.tar.bz2
fixture failed-extract
MODEL_FETCH_STATUS=7
reject debian
test ! -d gnu/dist/texinfo
fixture incomplete-texinfo
mkdir -p external/gpl3/binutils/dist gnu/dist/texinfo
reject freebsd
fixture symlink-archive
ln -s missing external/gpl3/binutils/binutils-2.23.2.tar.bz2
reject debian
test -L external/gpl3/binutils/binutils-2.23.2.tar.bz2
# Assert the real wrapper retains both offline early exits and invokes the
# shared stage only after bootstrap, before the tools-only exit.
awk '
  /\[ "\$mode" != preflight \] \|\| exit 0/ {pre=NR}
  /host_build makewrapper/ {boot=NR}
  /\[ "\$mode" != bootstrap \] \|\| exit 0/ {bootexit=NR}
  /minix_host_build_tools "\$host" "\$work"/ {stage=NR}
  /\[ "\$mode" != tools \] \|\| exit 0/ {toolsexit=NR}
  /host_build.* release/ {release=NR}
  END {exit !(pre && pre<boot && boot<bootexit && bootexit<stage &&
              stage<toolsexit && toolsexit<release)}
' "$root/releasetools/test_i386_host_build.sh"
echo 'PASS: both modeled source stages precede tools, fail before build on bad inputs, preflight/bootstrap remain offline'
