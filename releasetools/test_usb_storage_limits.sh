#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$root"
case "${USB_STORAGE_UBSAN:-0}" in
  0) set -- ;;
  1) set -- -fsanitize=undefined -fno-sanitize-recover=all ;;
  *) exit 1 ;;
esac
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cat > "$work/test.c" <<'C'
#include <assert.h>
#include "storage_limits.h"
int main(void) {
    uint64_t size=0;
    uint32_t lba=0;
    unsigned long n;
    assert(!usb_storage_capacity(0,512,&size) && size==512);
    assert(!usb_storage_capacity(0x7fffff,512,&size) && size==UINT64_C(4294967296));
    assert(!usb_storage_capacity(0xfffffffe,512,&size) && size==UINT64_C(2199023255040));
    assert(usb_storage_capacity(UINT32_MAX,512,&size)==EOVERFLOW);
    assert(usb_storage_capacity(0,4096,&size)==EINVAL);
    n=4096; assert(!usb_storage_window(512,2048,1024,&n,&lba) && n==1024 && lba==3);
    n=512; assert(!usb_storage_window(512,2048,2048,&n,&lba) && n==0);
    n=512; assert(usb_storage_window(1,2048,0,&n,&lba)==EINVAL);
    n=512; assert(usb_storage_window(UINT64_C(0xfffffffffffffe00),2048,512,&n,&lba)==EOVERFLOW);
    n=1024; assert(usb_storage_window((uint64_t)UINT32_MAX*512,2048,0,&n,&lba)==EOVERFLOW);
}
C
"${CC:-cc}" "$@" -std=c99 -Wall -Wextra -Werror -Iminix/drivers/usb/usb_storage "$work/test.c" -o "$work/test"
"$work/test"
echo 'USB storage capacity/transfer fixtures passed'

# Exact production wire functions and adapter bodies; never submit a real URB.
src=minix/drivers/usb/usb_storage
awk '/^static unsigned int (current_cbw_tag|last_cbw_tag) / || /^static uint32_t last_cbw_length,/ || /^static int last_cbw_cmd,/ || /^static uint8_t last_cbw_flags;$/ || /^static uint64_t request_generation;$/ { print }' \
    "$src/usb_storage.c" > "$work/usb-storage-bot-adapter.inc"
awk '/^(mass_storage_request_current|mass_storage_send_scsi_(cbw_out|data_in|data_out|csw_in))\(/ { active=1; print "static int"; count++ }
    active {print} active && /^}/ {active=0}
    END {if(count!=5 || active)exit 1}' "$src/usb_storage.c" >> "$work/usb-storage-bot-adapter.inc"
for fixture in bot bot_adapter; do
    "${CC:-cc}" "$@" -std=c99 -Wall -Wextra -Werror -pedantic -I "$src" -I "$work" \
        "$src/scsi.c" "$src/bulk.c" "releasetools/test_usb_storage_$fixture.c" -o "$work/$fixture"
    "$work/$fixture" > "$work/$fixture.log" || { cat "$work/$fixture.log"; exit 1; }
    tail -1 "$work/$fixture.log"
done
awk '/^static uint64_t request_generation;$/ {print}
    /^mass_storage_(request_current|get_endpoints|parse_descriptors)\(/ { active=1; print "static int"; count++ }
    active {print} active && /^}/ {active=0}
    END {if(count!=3 || active)exit 1}' "$src/usb_storage.c" > "$work/usb-storage-enum.inc"
shared=minix/drivers/usb/usb2hcd
"${CC:-cc}" "$@" -std=c99 -Wall -Wextra -Werror -pedantic -I "$src" -I "$shared" -I "$work" \
    "$shared/configuration_descriptor.c" "$shared/mass_storage.c" releasetools/test_usb_storage_enum.c -o "$work/enum"
"$work/enum" > "$work/enum.log" || { cat "$work/enum.log"; exit 1; }
tail -1 "$work/enum.log"
awk '/^#define MAX_PERIPHS/ {active=1} active && /^#endif/ {exit} active {print}' \
    "$src/usb_storage.h" > "$work/usb-storage-media-types.inc"
awk '/^mass_storage_(request_current|try_first_open|transfer_restrictions|open)\(/ {active=1; print "static int"; count++}
    /^static int mass_storage_close\(/ && !/;$/ {active=1; count++}
    /^mass_storage_transfer\(/ {active=1; print "static ssize_t"; count++}
    /^mass_storage_(select|part)\(/ {active=1; print "static struct device *"; count++}
    /^#ifdef MASS_USE_GEOMETRY$/ {legacy_geometry=1}
    /^#else$/ && legacy_geometry==1 {legacy_geometry=2}
    /^mass_storage_geometry\(devminor_t minor,/ && legacy_geometry==2 {active=1; geometry=1; print "static void"; count++}
    /^usb_driver_(connect|disconnect)\(/ {active=1; print "static void"; count++}
    active && !(geometry && /^#endif/) {print} active && /^}/ {active=0;geometry=0}
    END {if(count!=11 || active)exit 1}' "$src/usb_storage.c" > "$work/usb-storage-media.inc"
"${CC:-cc}" "$@" -std=c99 -Wall -Wextra -Werror -pedantic -I "$src" -I "$work" \
    "$src/scsi.c" "$src/bulk.c" releasetools/test_usb_storage_media.c -o "$work/media"
"$work/media" > "$work/media.log" || { cat "$work/media.log"; exit 1; }
tail -1 "$work/media.log"
case "${USB_STORAGE_TARGET_COMPILE:-0}" in
  0) exit 0 ;;
  1) ;;
  *) exit 1 ;;
esac
mkdir "$work/machine"
for dir in sys/arch/i386/include minix/include/arch/i386/include; do
    for header in "$root/$dir/"*; do ln -sf "$header" "$work/machine/${header##*/}"; done
done
ln -s "$root/sys/arch/i386/include" "$work/i386"
ln -s "$root/sys/arch/x86/include" "$work/x86"
ln -s "$root/sys/sys/stdint.h" "$work/stdint.h"
for mode in UP SMP; do
    set --
    [ "$mode" = UP ] || set -- -DCONFIG_SMP -DCONFIG_MAX_CPUS=8
    for unit in scsi bulk usb_storage urb_helper configuration_descriptor mass_storage; do
        case "$unit" in configuration_descriptor|mass_storage) dir=$shared;; *) dir=$src;; esac
        "${CC:-cc}" -m32 -std=gnu99 -O2 -fno-builtin -ffreestanding -fno-pie -fno-pic \
            -D__minix -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 -DMINIX_EXPECTED_IPC_PAYLOAD=56 "$@" \
            -I"$work" -Iminix/include/minix/ipc_abi/legacy -Iminix/include -Iinclude -Isys -Iminix \
            -Wall -Wstrict-prototypes -Wmissing-prototypes -Wpointer-arith -Wreturn-type \
            -Wswitch -Wshadow -Wcast-qual -Wwrite-strings -Wextra -Wno-unused-parameter \
            -Wno-sign-compare -Wno-pointer-sign -Wno-unused -Werror \
            -c "$dir/$unit.c" -o "$work/$mode-$unit.o"
        readelf -h "$work/$mode-$unit.o" > "$work/elf"
        grep -q 'Class:.*ELF32' "$work/elf"
        grep -q 'Machine:.*Intel 80386' "$work/elf"
    done
    ld -m elf_i386 -r "$work/$mode-"*.o -o "$work/$mode.o"
    nm -u "$work/$mode.o" > "$work/imports"
    if grep -Eq '[[:space:]](check_csw|create_scsi_cmd|check_read_capacity_reply|init_cbw|init_csw|blocking_urb_submit|usb2_[[:alnum:]_]+)$' "$work/imports"; then
        echo "Unresolved USB storage internal symbols" >&2; exit 1
    fi
    echo "USB storage actual i386 $mode ELF32 service object link passed"
done
