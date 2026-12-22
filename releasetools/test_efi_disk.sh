#!/bin/sh
# Host fixtures for early boot. Never access a real device or host fstab.
set -eu
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sed -n '/^efi_fstab()/,/^)/p' etc/rc.minix > "$work/helper"
. "$work/helper"
printroot() { echo "$root"; }
cat > "$work/original" <<'TABLE'
/dev/c0d1p0s0	/	mfs rw 0 1
/dev/c0d1p0s2 /usr mfs rw 0 2
/dev/c0d1p0s1 /home mfs rw 0 2
/dev/c0d1p1 /data mfs ro 0 0
# custom /dev/c0d1p0s1
TABLE
cp "$work/original" "$work/table"
root=/dev/c0d0p0s0
efi_fstab "$work/table"
cmp "$work/original" "$work/table"
echo '# MINIX EFI follow root disk' >> "$work/original"
cp "$work/original" "$work/table"
efi_fstab "$work/table"
sed '1,3s/c0d1/c0d0/' "$work/original" > "$work/expected"
cmp "$work/expected" "$work/table"
efi_fstab "$work/table"
cmp "$work/expected" "$work/table"
root=/dev/c0d1p0s0
efi_fstab "$work/table"
cmp "$work/original" "$work/table"
root=/dev/c0d7p0s0
efi_fstab "$work/table"
sed '1,3s/c0d1/c0d7/' "$work/original" > "$work/expected"
cmp "$work/expected" "$work/table"
root=/dev/c0d1p0s0
efi_fstab "$work/table"
root=/dev/unknown
if efi_fstab "$work/table"; then exit 1; fi
cmp "$work/original" "$work/table"

# Direct GPT root fstab uses a separate marker and preserves custom mounts.
cat > "$work/gpt-table" <<'TABLE'
/dev/c0d1p1 / mfs rw 0 1
/dev/c0d1p3 /usr mfs rw 0 2
/dev/c0d1p2 /home mfs rw 0 2
/dev/c0d1p0 /efi msdos rw 0 0
# MINIX EFI GPT follow root disk
TABLE
cp "$work/gpt-table" "$work/gpt-original"
root=/dev/c0d7p1
efi_fstab "$work/gpt-table"
sed '1,3s/c0d1/c0d7/' "$work/gpt-original" > "$work/gpt-expected"
cmp "$work/gpt-table" "$work/gpt-expected"
root=/dev/c0d0p0s0
if efi_fstab "$work/gpt-table"; then exit 1; fi
cmp "$work/gpt-table" "$work/gpt-expected"

# Compile the production path decoder against synthetic UEFI nodes.
cat > "$work/path.c" <<'C'
#include <assert.h>
#include <stdint.h>
#include <stddef.h>
#include <string.h>
#define copy_bytes memcpy
typedef unsigned long UINTN;
typedef uint8_t UINT8;
typedef int BOOLEAN, EFI_STATUS;
typedef void *EFI_HANDLE;
typedef struct { UINT8 type, sub, len, high; } EFI_DEVICE_PATH;
typedef struct { UINT8 data[10]; } SATA_DEVICE_PATH;
#define FALSE 0
#define TRUE 1
#define EFI_SUCCESS 0
#define EFI_NOT_FOUND 1
#define EFI_INVALID_PARAMETER 2
#define EFI_UNSUPPORTED 3
#define EFI_ERROR(s) ((s)!=0)
#define uefi_call_wrapper(fn,n,dev,protocol,out) ((node=(dev)),0)
#define IsDevicePathEnd(n) ((n)->type==127)
#define DevicePathNodeLength(n) ((n)->len)
#define DevicePathType(n) ((n)->type)
#define DevicePathSubType(n) ((n)->sub)
#define NextDevicePathNode(n) ((EFI_DEVICE_PATH *)((UINT8 *)(n)+(n)->len))
#define MESSAGING_DEVICE_PATH 3
#define MSG_SATA_DP 18
#define MSG_ATAPI_DP 1
#define MEDIA_DEVICE_PATH 4
#define MEDIA_HARDDRIVE_DP 1
C
sed -n '/^boot_identity(EFI_HANDLE/,/^}/p' sys/arch/i386/stand/efiboot/minix_efi.c > "$work/mbr-body"
echo 'static EFI_STATUS' >> "$work/path.c"
cat "$work/mbr-body" >> "$work/path.c"
sed -n '/^boot_disk(EFI_HANDLE/,/^}/p' sys/arch/i386/stand/efiboot/minix_efi.c > "$work/body"
echo 'static EFI_STATUS' >> "$work/path.c"
cat "$work/body" >> "$work/path.c"
cat >> "$work/path.c" <<'C'
int main(void) {
    UINT8 path[] = {1,1,4,0, 3,18,10,0,1,0,255,255,0,0, 127,255,4,0};
    UINT8 ide[] = {3,1,8,0,0,1,0,0, 127,255,4,0};
    UINT8 hd[46] = {4,1,42,0,[24]=0x12,0xab,0,0xff,[40]=1,1,127,255,4,0};
    char id[64] = {0};
    assert(boot_identity(hd,id,sizeof(id))==0 && !strcmp(id,"kernel rootmbr=12ab00ff"));
    hd[41]=2;
    assert(boot_identity(hd,id,sizeof(id))==EFI_UNSUPPORTED);
    hd[40]=2;
    hd[39]=0x42;
    assert(boot_identity(hd,id,sizeof(id))==0);
    assert(!strcmp(id,"kernel rootesp=12ab00ff000000000000000000000042"));
    assert(boot_identity(hd,id,10)==EFI_INVALID_PARAMETER);
    memset(hd+24,0,16);
    assert(boot_identity(hd,id,sizeof(id))==EFI_UNSUPPORTED);
    hd[2]=24;
    assert(boot_identity(hd,id,sizeof(id))==EFI_INVALID_PARAMETER);
    BOOLEAN sata;
    UINTN d;
    assert(boot_disk(path,&sata,&d)==0 && sata && d==1);
    path[8]=0;
    assert(boot_disk(path,&sata,&d)==0 && sata && d==0);
    path[6]=4;
    assert(boot_disk(path,&sata,&d)==EFI_INVALID_PARAMETER);
    assert(boot_disk(ide,&sata,&d)==0 && !sata && d==1);
    ide[5]=0;
    assert(boot_disk(ide,&sata,&d)==0 && !sata && d==0);
    ide[5]=2;
    assert(boot_disk(ide,&sata,&d)==EFI_INVALID_PARAMETER);
    ide[1]=5;
    assert(boot_disk(ide,&sata,&d)==EFI_UNSUPPORTED);
    return 0;
}
C
cc -std=c99 -Wall -Wextra -Werror "$work/path.c" -o "$work/path"
"$work/path"
echo 'EFI disk path and fstab checks passed'

# Exercise the installer and resolver on regular files in a private directory.
sed -n '/^uefi_compare_region()/,/^}/p; /^uefi_disk_signature()/,/^)/p' minix/commands/setup/setup.sh > "$work/sign"
sed 's|"/dev/c0d0"|"./devc0d0"|' minix/commands/cdprobe/cdprobe.c > "$work/probe.c"
cc -Wall -Wextra -Werror -Iminix/include -Iminix/commands/cdprobe "$work/probe.c" minix/commands/cdprobe/gpt.c -o "$work/probe"
(
    cd "$work"
    . ./sign
    if ! stat -f %z sign >/dev/null 2>&1; then
        stat() { command stat -c %s "$3"; }
    fi
    dd if=/dev/zero of=devc0d0 bs=1024 count=1 2>/dev/null
    printf '\201' | dd of=devc0d0 bs=1 seek=450 conv=notrunc 2>/dev/null
    printf '\357' | dd of=devc0d0 bs=1 seek=466 conv=notrunc 2>/dev/null
    printf '\125\252' | dd of=devc0d0 bs=1 seek=510 conv=notrunc 2>/dev/null
    cp devc0d0 original
    uefi_disk_signature devc0d0 .
    dd if=id of=original bs=1 seek=440 conv=notrunc 2>/dev/null
    cmp devc0d0 original
    signature=$(od -An -tx1 id | tr -d ' \n')
    test "$(./probe -M "$signature")" = /dev/c0d0p0s0
    mv devc0d0 devc0d1
    test "$(./probe -M "$signature")" = /dev/c0d1p0s0
    mv devc0d1 devc0d7
    test "$(./probe -M "$signature")" = /dev/c0d7p0s0
    cp devc0d7 devc0d0
    if ./probe -M "$signature"; then exit 1; fi
    rm devc0d0 devc0d7
    if ./probe -M "$signature"; then exit 1; fi
    if ./probe -M 00000000; then exit 1; fi
)
echo 'MBR signature fixtures passed'

PYTHONPATH=releasetools python3 - "$work" <<'PYTEST'
import pathlib
import sys
from test_gpt_probe import image, GUID
p=pathlib.Path(sys.argv[1])
(p/"gpt-good").write_bytes(image(profile=True))
(p/"gpt-wrong").write_bytes(image())
bad=image(profile=True); bad[-512+16] ^= 1
(p/"gpt-badcrc").write_bytes(bad)
(p/"esp-id").write_text(GUID.hex())
PYTEST
(
    cd "$work"
    id=$(cat esp-id)
    cp gpt-good devc0d1
    test "$(./probe -P "$id")" = /dev/c0d1p1
    mv devc0d1 devc0d7
    test "$(./probe -P "$id")" = /dev/c0d7p1
    cmp devc0d7 gpt-good
    cp devc0d7 devc0d0
    if ./probe -P "$id"; then exit 1; fi
    rm devc0d0 devc0d7
    cp gpt-wrong devc0d0
    if ./probe -P "$id"; then exit 1; fi
    cp gpt-badcrc devc0d0
    if ./probe -P "$id"; then exit 1; fi
    rm devc0d0
    if ./probe -P "$id"; then exit 1; fi
    if ./probe -P 00000000000000000000000000000000; then exit 1; fi
)
echo 'GPT boot identity fixtures passed'
