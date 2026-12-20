#!/bin/sh
# Build the MINIX-only profile of NetBSD's native EFI boot path with GNU-EFI.
# The legacy i386 cross-toolchain cannot link a PE32+ application.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then
    echo "usage: $0 output.efi [hdd|cd|installed|usb]" >&2
    exit 2
fi
out=$(realpath -m "$1")
case ${2:-hdd} in
    hdd) profile_flag= ;;
    cd) profile_flag=-DMINIX_EFI_CD ;;
    installed) profile_flag=-DMINIX_EFI_INSTALLED ;;
    usb) profile_flag=-DMINIX_EFI_USB ;;
    *) echo "Invalid EFI boot profile: $2" >&2; exit 2 ;;
esac
case ${MINIX_EFI_CONSOLE:-serial} in
    serial) console_flag= ;;
    display) console_flag=-DMINIX_EFI_DISPLAY ;;
    auto) console_flag="-DMINIX_EFI_DISPLAY -DMINIX_EFI_CONSOLE_MENU" ;;
    *) echo "Invalid EFI console profile: $MINIX_EFI_CONSOLE" >&2; exit 2 ;;
esac
case ${MINIX_EFI_ACPI_SERVICE:-0} in
    0) acpi_flag= ;;
    1) acpi_flag=-DMINIX_EFI_ACPI_SERVICE ;;
    *) echo "Invalid EFI ACPI service profile" >&2; exit 2 ;;
esac
lib=${EFI_LIBDIR:-/usr/lib}
inc=${EFI_INCLUDEDIR:-/usr/include/efi}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
mkdir "$tmp/machine"
cat > "$tmp/machine/asm.h" <<'HEADER'
#define _C_LABEL(x) x
#define ENTRY(x) .globl x; x:
HEADER
: > "$tmp/machine/specialreg.h"
cc -m64 -I"$tmp" -c "$root/sys/arch/i386/stand/efiboot/bootx64/multiboot64.S" -o "$tmp/trampoline.o"
cc -m64 -I"$inc" -I"$inc/x86_64" -DEFI_FUNCTION_WRAPPER $profile_flag $console_flag $acpi_flag \
    -fpic -ffreestanding -fshort-wchar -fno-stack-protector -fno-strict-aliasing \
    -fno-builtin -mno-red-zone -Wall -Wextra -Werror -O2 \
    -c "$root/sys/arch/i386/stand/efiboot/minix_efi.c" -o "$tmp/minix.o"
ld -m elf_x86_64 -nostdlib -znocombreloc -T "$lib/elf_x86_64_efi.lds" \
    -shared -Bsymbolic "$lib/crt0-efi-x86_64.o" "$tmp/minix.o" "$tmp/trampoline.o" \
    -L"$lib" -lefi -lgnuefi -o "$tmp/minix.so"
if nm -u "$tmp/minix.so" | grep -q .; then
    nm -u "$tmp/minix.so"
    exit 1
fi
mkdir -p "$(dirname "$out")"
objcopy -j .text -j .sdata -j .data -j .dynamic -j .dynsym \
    -j .rel -j .rela -j .reloc --target=efi-app-x86_64 "$tmp/minix.so" "$out"
test -s "$out"
file "$out"
