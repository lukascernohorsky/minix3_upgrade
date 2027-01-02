#!/bin/sh
# Native AMD64 DEVELOPMENT RAM-root media. Never release or install media.
# Only regular, fresh output files are written; never a host or target disk.
set -eu
[ "$#" = 7 ] || {
    echo "usage: $0 NBMAKEFS EFI KERNEL SERVICES INIT OUTPUT-DIR usb|both" >&2; exit 2;
}
makefs=$(realpath "$1")
efi=$2; kernel=$3; services=$4; init=$5; out=$6; mode=$7
case "$mode" in usb|both) ;; *) exit 2;; esac
test -x "$makefs"
test -d "$services"
test ! -e "$out"; test ! -L "$out"
if [ "$mode" = both ]; then command -v xorriso >/dev/null; fi
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
mkdir -p "$work/tree/EFI/BOOT" "$work/result"
file_ok()
{
    test -f "$1"; test ! -L "$1"
    size=$(wc -c < "$1")
    test "$size" -ge 64 && test "$size" -le 67108864
}
copy_elf()
{
    file_ok "$1"
    "${READELF:-readelf}" -hW "$1" > "$work/header"
    grep -Eq 'Class:[[:space:]]+ELF64' "$work/header"
    grep -Eq 'Type:[[:space:]]+EXEC' "$work/header"
    grep -Fq 'Advanced Micro Devices X86-64' "$work/header"
    cp "$1" "$work/tree/$2"
}
file_ok "$efi"
"${OBJDUMP:-objdump}" -p "$efi" > "$work/pe"
grep -Fq 'file format pei-x86-64' "$work/pe"
grep -Eq 'Subsystem[[:space:]]+0000000a[[:space:]]+\(EFI application\)' "$work/pe"
cp "$efi" "$work/tree/EFI/BOOT/BOOTX64.EFI"
copy_elf "$kernel" kernel
"${NM:-nm}" "$kernel" > "$work/kernel-symbols"
if grep -Eq 'amd64_test_|test_gate' "$work/kernel-symbols"; then exit 1; fi
test -f "$services/SHA256SUMS"
test "$(wc -l < "$services/SHA256SUMS")" -eq 11
for name in ds rs pm sched vfs memory tty mib vm pfs mfs; do
    file=$name; [ "$name" != vm ] || file=vm-boot
    src="$services/$file.elf"
    file_ok "$src"
    expected=$(awk -v file="$file.elf" '$2==file {print $1; ++n} END{if(n!=1)exit 1}' "$services/SHA256SUMS")
    printf "%s\n" "$expected" | grep -Eq "^[[:xdigit:]]{64}$"
    actual=$(sha256sum "$src" | awk '{print $1}')
    test "$expected" = "$actual"
    copy_elf "$src" "$name"
done
copy_elf "$init" init
# Ensure nobody passed a probe copied under every module name.
(cd "$work/tree" && sha256sum kernel ds rs pm sched vfs memory tty mib vm pfs mfs init | awk '{print $1}' | sort -u > "$work/distinct")
test "$(wc -l < "$work/distinct")" -eq 13
cat > "$work/tree/README.TXT" <<'NOTICE'
MINIX 3 AMD64 DEVELOPMENT RAM-ROOT QUALIFICATION
NOT A RELEASE OR INSTALLER. No SATA root; no installed-disk boot.
The contained VM is the explicitly boot-only native VM.
NOTICE
(cd "$work/tree" && sha256sum EFI/BOOT/BOOTX64.EFI kernel ds rs pm sched vfs memory tty mib vm pfs mfs init README.TXT) > "$work/result/MODULE-SHA256SUMS"
# Same NetBSD FAT builder and geometry as the existing i386 image path.
"$makefs" -t msdos -s 67108864 -o "F=32,c=1,hidden_sectors=2048" "$work/usb-fat.img" "$work/tree"
test "$(wc -c < "$work/usb-fat.img")" -eq 67108864
hex_at()
{
    od -An -tx1 -j "$2" -N "$3" "$1" | tr -d '[:space:]'
}
test "$(hex_at "$work/usb-fat.img" 82 8)" = 4641543332202020
test "$(hex_at "$work/usb-fat.img" 28 4)" = 00080000
test "$(hex_at "$work/usb-fat.img" 510 2)" = 55aa
# Fixed 1 MiB-aligned, 64 MiB FAT32 ESP. MBR type 0xef, no BIOS boot
# code, start LBA 2048, length 131072 sectors, little endian.
usb="$work/result/minix-amd64-dev-ram-usb.img"
dd if=/dev/zero of="$usb" bs=1 count=446 2>/dev/null
printf '\000\376\377\377\357\376\377\377\000\010\000\000\000\000\002\000' >> "$usb"
dd if=/dev/zero bs=1 count=48 2>/dev/null >> "$usb"
printf '\125\252' >> "$usb"
test "$(wc -c < "$usb")" -eq 512
test "$(hex_at "$usb" 446 16)" = 00feffffeffeffff0008000000000200
test "$(hex_at "$usb" 510 2)" = 55aa
dd if="$work/usb-fat.img" of="$usb" bs=512 seek=2048 conv=notrunc 2>/dev/null
test "$(wc -c < "$usb")" -eq 68157440
dd if="$usb" of="$work/recovered-fat.img" bs=512 skip=2048 2>/dev/null
cmp "$work/usb-fat.img" "$work/recovered-fat.img"
echo "PASS: actual 64 MiB FAT32 ESP, MBR type ef, complete readback in development USB image"
if [ "$mode" = both ]; then
    # El Torito's 16-bit count requires a smaller FAT16 boot image.
    mkdir "$work/iso"
    "$makefs" -t msdos -s 32505856 -o "F=16,c=4" "$work/iso/efi-boot.img" "$work/tree"
    test "$(wc -c < "$work/iso/efi-boot.img")" -eq 32505856
    test "$(hex_at "$work/iso/efi-boot.img" 54 8)" = 4641543136202020
    test "$(hex_at "$work/iso/efi-boot.img" 510 2)" = 55aa
    # Also expose the complete EFI tree and loader modules as ordinary
    # ISO files, so file-copy USB preparation uses the same payload.
    cp -R "$work/tree/." "$work/iso/"
    iso="$work/result/minix-amd64-dev-ram.iso"
    xorriso -as mkisofs -R -V MINIX3_AMD64_DEV_RAM -e efi-boot.img -no-emul-boot -o "$iso" "$work/iso"
    xorriso -indev "$iso" -report_el_torito plain > "$work/catalog" 2>&1
    grep -Eq 'El Torito boot img.*UEFI.* y .*none' "$work/catalog"
    xorriso -abort_on FAILURE -osirrox on -indev "$iso" -extract /efi-boot.img "$work/extracted.img"
    cmp "$work/iso/efi-boot.img" "$work/extracted.img"
    mkdir -p "$work/iso-files"
    (cd "$work/tree" && find . -type f -print | LC_ALL=C sort) > "$work/iso-files.list"
    while IFS= read -r file; do
        path=${file#./}
        mkdir -p "$work/iso-files/$(dirname "$path")"
        xorriso -abort_on FAILURE -osirrox on -indev "$iso" -extract "/$path" "$work/iso-files/$path" >/dev/null 2>&1
    done < "$work/iso-files.list"
    (cd "$work/iso-files" && sha256sum -c "$work/result/MODULE-SHA256SUMS")
    echo "PASS: actual EFI El Torito ISO, full embedded FAT16 image readback and matching ISO EFI tree"
else
    echo "USB image only; ISO not built"
fi
cp "$work/tree/README.TXT" "$work/result/"
(cd "$work/result" && sha256sum minix-amd64-dev-ram* > IMAGE-SHA256SUMS)
mkdir "$out"
cp "$work/result/"* "$out/"
echo "Development RAM-root media only; no installation or release qualification"
