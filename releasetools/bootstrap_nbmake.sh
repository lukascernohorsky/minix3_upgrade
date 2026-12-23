#!/bin/sh
# Build the in-tree NetBSD make as a host program in a fresh external dir.
# This is a standalone test tool, not a bypass of build.sh qualification.
set -eu
[ "$#" -eq 1 ] && [ -d "$1" ] || {
    echo "usage: $0 empty-external-build-directory" >&2
    exit 2
}
root=$(cd "$(dirname "$0")/.." && pwd -P)
out=$(cd "$1" && pwd -P)
case "$out" in
    "$root"|"$root/"*) echo "choose a build directory outside the source tree" >&2; exit 2 ;;
esac
[ -z "$(ls -A "$out")" ] || {
    echo "nbmake bootstrap directory is not empty" >&2
    exit 2
}
cd "$out"
env CC="${HOST_CC:-cc}" CFLAGS="-O" sh "$root/tools/make/configure" > configure.log 2>&1 ||
    { cat configure.log; exit 1; }
env _TOOL_PREFIX=nb HOST_CC="${HOST_CC:-cc}" sh buildmake.sh > build.log 2>&1 ||
    { cat build.log; exit 1; }
test -x "$out/nbmake"
