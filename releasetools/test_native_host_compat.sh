#!/bin/sh
# Compile real NetBSD host-tool compatibility objects with the host compiler;
# this is not a complete host-tool or target release build.
set -eu
[ "$#" -eq 1 ] || { echo "usage: $0 PATH_TO_NBMAKE" >&2; exit 2; }
nbmake=$(command -v "$1")
case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
cd "$(dirname "$0")/.."
root=$PWD
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
cat > "$work/client.c" <<'CLIENT'
#include "nbtool_config.h"
#include <cdbr.h>
#include <cdbw.h>
#include <fcntl.h>
#include <unistd.h>
int main(int argc, char **argv)
{
    const char key[] = "metadata";
    const char data[] = "ordinary payload";
    char description[16] = "host-test";
    struct cdbw *w;
    struct cdbr *r;
    const void *value;
    size_t size;
    int fd;
    if (argc != 2 || !(w = cdbw_open())) return 1;
    fd = open(argv[1], O_WRONLY | O_CREAT | O_TRUNC, 0600);
    if (fd < 0 || cdbw_put(w, key, sizeof key, data, sizeof data) ||
        cdbw_output(w, fd, description, cdbw_stable_seeder) ||
        close(fd)) return 2;
    cdbw_close(w);
    r = cdbr_open(argv[1], CDBR_DEFAULT);
    if (!r || cdbr_entries(r) != 1 ||
        cdbr_find(r, key, sizeof key, &value, &size) ||
        size != sizeof data || memcmp(value, data, size)) return 3;
    cdbr_close(r);
    return 0;
}
CLIENT
for machine in i386 amd64; do
    case "$machine" in i386) arch=i386;; amd64) arch=x86_64;; esac
    obj="$work/$machine"
    mkdir "$obj"
    MAKEOBJDIR="$obj" MAKESYSPATH="$root/share/mk" "$nbmake" \
        -m "$root/share/mk" -C "$root/tools/compat" \
        MACHINE="$machine" MACHINE_ARCH="$arch" NETBSDSRCDIR="$root" \
        _SRC_TOP_OBJ_="$obj" USETOOLS=yes HOST_CC="${HOST_CC:-cc}" \
        HOST_CFLAGS="-O2 -Werror=implicit-function-declaration" \
        cdbr.lo cdbw.lo mi_vector_hash.lo fpurge.lo
    "${HOST_CC:-cc}" -DHAVE_NBTOOL_CONFIG_H=1 -D_FILE_OFFSET_BITS=64 \
        -I"$obj" -I"$obj/include" -I"$root/tools/compat" -I"$root/tools/compat/sys" \
        "$work/client.c" "$obj/cdbr.lo" "$obj/cdbw.lo" "$obj/mi_vector_hash.lo" \
        -o "$obj/client"
    "$obj/client" "$obj/ordinary.cdb"
    echo "PASS: $machine native host compat objects and actual CDB roundtrip"
done
