#!/bin/sh
# Build the real NetBSD host compatibility archive and host install/stat
# tools; then install selected architecture headers into private SDKs.
# This is not a complete host-tool or target release build.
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
        all
    "${HOST_CC:-cc}" -DHAVE_NBTOOL_CONFIG_H=1 -D_FILE_OFFSET_BITS=64 \
        -I"$obj" -I"$obj/include" -I"$root/tools/compat" -I"$root/tools/compat/sys" \
        "$work/client.c" "$obj/libnbcompat.a" -o "$obj/client"
    "$obj/client" "$obj/ordinary.cdb"
    echo "PASS: $machine native host compat archive and actual CDB roundtrip"

    # Both targets use the same host-native installer and stat utility.
    # Use the first real compatibility archive to build these host tools.
    if [ "$machine" = i386 ]; then
        mkdir "$work/install" "$work/stat" "$work/tools"
        hostmake()
        {
            hostobj=$1; dir=$2; shift 2
            MAKEOBJDIR="$hostobj" MAKESYSPATH="$root/share/mk" "$nbmake" \
                -m "$root/share/mk" -C "$root/$dir" \
                MACHINE=i386 MACHINE_ARCH=i386 NETBSDSRCDIR="$root" \
                _SRC_TOP_OBJ_="$hostobj" USETOOLS=yes TOOLDIR="$work/tools" \
                HOST_CC="${HOST_CC:-cc}" "$@"
        }
        hostmake "$work/install" tools/binstall COMPATOBJ="$obj" xinstall
        hostmake "$obj" tools/compat INSTALL="$work/install/xinstall" install
        hostmake "$work/stat" tools/stat stat
        test -x "$work/install/xinstall"
        test -x "$work/stat/stat"
    fi

    sdk="$work/sdk-$machine"
    mkdir -p "$sdk/usr/include/$machine" "$sdk/usr/include/x86"
    headmake()
    {
        dir=$1; shift
        MAKESYSPATH="$root/share/mk" "$nbmake" -m "$root/share/mk" -C "$root/$dir" \
            MACHINE="$machine" MACHINE_ARCH="$arch" NETBSDSRCDIR="$root" \
            _SRC_TOP_OBJ_="$obj" USETOOLS=no MKUNPRIVED=yes DESTDIR="$sdk" \
            INSTALL="$work/install/xinstall" TOOL_STAT="$work/stat/stat" "$@"
    }
    count=0
    for dir in "sys/arch/$machine/include" "minix/include/arch/$arch/include" sys/arch/x86/include; do
        headmake "$dir" includes
        dst=$(headmake "$dir" -V INCSDIR)
        for header in $(headmake "$dir" -V '${INCS}'); do
            cmp "$root/$dir/$header" "$sdk$dst/$header"
            count=$((count+1))
        done
    done
    headmake sys/arch incinstall
    test "$(readlink "$sdk/usr/include/machine")" = "$machine"
    test "$(readlink "$sdk/usr/include/float.h")" = machine/float.h
    test -s "$sdk/METALOG"
    test "$(find "$sdk/usr/include" -type f | wc -l)" -eq "$count"
    echo "PASS: $machine actual nbmake installed $count architecture headers and two relative aliases"
done
