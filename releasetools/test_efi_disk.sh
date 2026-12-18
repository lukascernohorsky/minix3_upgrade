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
root=/dev/unknown
if efi_fstab "$work/table"; then exit 1; fi
cmp "$work/original" "$work/table"

# Compile the production path decoder against synthetic UEFI nodes.
cat > "$work/path.c" <<'C'
#include <assert.h>
#include <stdint.h>
#include <stddef.h>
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
C
sed -n '/^boot_disk(EFI_HANDLE/,/^}/p' sys/arch/i386/stand/efiboot/minix_efi.c > "$work/body"
echo 'static EFI_STATUS' >> "$work/path.c"
cat "$work/body" >> "$work/path.c"
cat >> "$work/path.c" <<'C'
int main(void) {
    UINT8 path[] = {1,1,4,0, 3,18,10,0,1,0,255,255,0,0, 127,255,4,0};
    UINT8 ide[] = {3,1,8,0,0,1,0,0, 127,255,4,0};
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
