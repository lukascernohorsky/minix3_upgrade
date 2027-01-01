#!/bin/sh
# Test production task-file logic on host and compile the actual i386 service.
set -eu
cd "$(dirname "$0")/.."
src=minix/drivers/storage/at_wini
cc=${CC:-cc}
tmp=$(mktemp -d "${TMPDIR:-/tmp}/ata-taskfile.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
hostflags='-std=c99 -O2 -Wall -Wextra -Werror -Wstrict-prototypes -Wmissing-prototypes'
$cc $hostflags -I"$src" releasetools/test_ata_taskfile_core.c "$src/ata_taskfile.c" -o "$tmp/core"
"$tmp/core"
if [ "${ATA_TASKFILE_UBSAN:-0}" = 1 ]; then
  $cc $hostflags -fsanitize=undefined -fno-sanitize-recover=all -I"$src" releasetools/test_ata_taskfile_core.c "$src/ata_taskfile.c" -o "$tmp/core-ubsan"
  "$tmp/core-ubsan"
fi
# Generate test-only excerpts of exact production functions and register definitions.
awk '$1 == "#define" && $2 ~ /^(REG_|LDH_|STATUS_|CMD_|ATA_IDENTIFY$|ATAPI_IDENTIFY$|SMART$|INITIALIZED$|IDENTIFIED$|ATAPI$|DEAF$|IGNORING$|DMA_ST_INT$|SCSI_READ10$|ATAPI_PACKETSIZE$|MAX_ERRORS$)/ { print $1, $2, $3 }' "$src/at_wini.h" > "$tmp/ata-registers.inc"
for pair in 'w_specify(void):specify' 'w_identify(void):identify' 'com_out_ext(struct command *cmd) /* Command block */:ext' 'do_transfer(const struct wini *wn, unsigned int count,:transfer'; do
  signature=${pair%:*}; name=${pair##*:}
  awk -v signature="static int $signature" 'index($0,signature)==1 && $0 !~ /;$/ { active=1 } active {print} active && /^}/ {done=1; exit} END{if(!done)exit 1}' "$src/at_wini.c" > "$tmp/ata-$name.inc"
done
$cc $hostflags -I"$src" -I"$tmp" releasetools/test_ata_taskfile_driver.c "$src/ata_taskfile.c" -o "$tmp/service"
"$tmp/service"
if [ "${ATA_TASKFILE_UBSAN:-0}" = 1 ]; then
  $cc $hostflags -fsanitize=undefined -fno-sanitize-recover=all -I"$src" -I"$tmp" releasetools/test_ata_taskfile_driver.c "$src/ata_taskfile.c" -o "$tmp/service-ubsan"
  "$tmp/service-ubsan"
fi
# The ATAPI PIO loop uses the same production error budget for a completed
# packet that transferred no requested bytes. Extract its exact function body.
awk '/^static int atapi_transfer\($/ {active=1} active {print} active && /^}/ {done=1; exit} END{if(!done)exit 1}' "$src/at_wini.c" > "$tmp/ata-atapi-transfer.inc"
$cc $hostflags -I"$tmp" releasetools/test_atapi_transfer_driver.c -o "$tmp/atapi-transfer"
"$tmp/atapi-transfer"
if [ "${ATA_TASKFILE_UBSAN:-0}" = 1 ]; then
  $cc $hostflags -fsanitize=undefined -fno-sanitize-recover=all -I"$tmp" releasetools/test_atapi_transfer_driver.c -o "$tmp/atapi-transfer-ubsan"
  "$tmp/atapi-transfer-ubsan"
fi
mkdir "$tmp/machine"
for dir in sys/arch/i386/include minix/include/arch/i386/include; do
  for h in "$PWD/$dir/"*; do ln -sf "$h" "$tmp/machine/${h##*/}"; done
done
ln -s "$PWD/sys/arch/i386/include" "$tmp/i386"
ln -s "$PWD/sys/arch/x86/include" "$tmp/x86"
ln -s "$PWD/sys/sys/stdint.h" "$tmp/stdint.h"
for mode in UP SMP; do
  modeflags=''; [ "$mode" = UP ] || modeflags='-DCONFIG_SMP -DCONFIG_MAX_CPUS=8'
  for file in at_wini ata_taskfile dma_prdt liveupdate; do
    $cc -m32 -std=gnu99 -O2 -fno-builtin -ffreestanding -fno-pie -fno-pic \
      -D__minix -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 -DMINIX_EXPECTED_IPC_PAYLOAD=56 $modeflags \
      -I"$tmp" -Iminix/include/minix/ipc_abi/legacy -Iminix/include -Iinclude -Isys -Iminix \
      -Wall -Wstrict-prototypes -Wmissing-prototypes -Wpointer-arith -Wreturn-type \
      -Wswitch -Wshadow -Wcast-qual -Wwrite-strings -Wextra -Wno-unused-parameter \
      -Wno-sign-compare -Wno-pointer-sign -Wno-unused -Werror \
      -c "$src/$file.c" -o "$tmp/$mode-$file.o"
    readelf -h "$tmp/$mode-$file.o" > "$tmp/elf"
    grep -q 'Class:.*ELF32' "$tmp/elf"; grep -q 'Machine:.*Intel 80386' "$tmp/elf"
  done
  ld -m elf_i386 -r "$tmp/$mode-at_wini.o" "$tmp/$mode-ata_taskfile.o" "$tmp/$mode-dma_prdt.o" "$tmp/$mode-liveupdate.o" -o "$tmp/$mode-driver.o"
  nm -u "$tmp/$mode-driver.o" > "$tmp/imports"
  if grep -q 'ata_taskfile_' "$tmp/imports"; then echo 'Unresolved ATA symbols' >&2; exit 1; fi
  nm -u "$tmp/$mode-ata_taskfile.o" > "$tmp/core-imports"
  if [ -s "$tmp/core-imports" ]; then cat "$tmp/core-imports" >&2; exit 1; fi
  printf 'Actual i386 %s driver objects: ELF32 and task-file link complete\n' "$mode"
done
# Standalone target C fixture, no i386 host libc installed or required.
$cc -m32 -std=gnu99 -O2 -nostdlib -static -ffreestanding -fno-builtin -fno-pie -fno-pic -fno-stack-protector \
  -D__minix -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 -DMINIX_EXPECTED_IPC_PAYLOAD=56 -DATA_TASKFILE_FREESTANDING \
  -I"$tmp" -Iminix/include/minix/ipc_abi/legacy -Iminix/include -Iinclude -Isys -Iminix -I"$src" \
  -Wl,-e,_start releasetools/test_ata_taskfile_core.c "$src/ata_taskfile.c" -o "$tmp/core32"
if [ "${ATA_TASKFILE_ELF32_COMPILE_ONLY:-0}" = 1 ]; then echo "ELF32 fixture linked; execution explicitly disabled"; exit 0; fi
${ELF32_RUNNER:-} "$tmp/core32"
echo 'Actual ELF32 arithmetic fixture passed'
