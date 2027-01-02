#!/bin/sh
# Sparse, inert raw-image controls of the actual installed SATA checker.
# No QEMU or physical devices. ISO extraction API is stubbed only when
# xorriso is unavailable; the raw ESP comparison is always real.
set -eu
cd "$(dirname "$0")/.."
check=$PWD/releasetools/verify_minix_installed_sata.sh
work=$(mktemp -d "${TMPDIR:-/tmp}/minix-sata-test.XXXXXX")
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
cat > "$work/fixture.c" <<'C'
#define _POSIX_C_SOURCE 200809L
#define _FILE_OFFSET_BITS 64
#include <fcntl.h>
#include <unistd.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#define SECTOR UINT64_C(512)
#define ESP_START (UINT64_C(8255488)*SECTOR)
#define ESP_BYTES UINT64_C(67108864)
static void le32(unsigned char *p,uint32_t n)
{ for(unsigned i=0;i<4;i++){p[i]=(unsigned char)n;n>>=8;} }
static void part(unsigned char *p,int boot,int type,uint32_t start,uint32_t count)
{ p[0]=(unsigned char)boot;p[4]=(unsigned char)type;le32(p+8,start);le32(p+12,count); }
static void write_at(int fd,const void *p,size_t n,uint64_t at)
{ if(pwrite(fd,p,n,(off_t)at)!=(ssize_t)n)exit(1); }
static void le16(unsigned char *p,uint16_t n)
{ p[0]=(unsigned char)n;p[1]=(unsigned char)(n>>8); }
static void mfs(int disk,uint32_t start,uint32_t count)
{
    /* Small synthetic, structurally consistent metadata only. The optional
     * production mkfs test below creates full filesystems independently. */
    const uint64_t base=(uint64_t)start*SECTOR;
    uint32_t zones=count/8, ninodes=128, imap=1, zmap=(zones+32767)/32768;
    uint32_t inodeblock=2+imap+zmap, first=inodeblock+2;
    unsigned char b[1024]={0};
    le32(b+0,ninodes);le16(b+6,imap);le16(b+8,zmap);le16(b+10,first);
    le16(b+14,1);le32(b+16,2147483647);le32(b+20,zones);le16(b+24,0x4d5a);
    le16(b+28,4096);
    write_at(disk,b,sizeof b,base+1024);
    unsigned char reserved=3;
    write_at(disk,&reserved,1,base+8192);
    write_at(disk,&reserved,1,base+(2+imap)*4096);
    memset(b,0,sizeof b);le16(b,040755);le16(b+2,2);
    le32(b+8,128);le32(b+24,first);
    write_at(disk,b,64,base+(uint64_t)inodeblock*4096);
    memset(b,0,sizeof b);le32(b,1);b[4]='.';le32(b+64,1);b[68]='.';b[69]='.';
    write_at(disk,b,128,base+(uint64_t)first*4096);
}
int main(int argc,char **argv)
{
    if(argc!=3)return 2;
    int disk=open(argv[1],O_CREAT|O_TRUNC|O_RDWR,0600),esp=open(argv[2],O_CREAT|O_TRUNC|O_RDWR,0600);
    if(disk<0||esp<0||ftruncate(disk,(off_t)UINT64_C(4294967296))||ftruncate(esp,(off_t)ESP_BYTES))return 1;
    unsigned char b[512]={0};
    le32(b+440,0x12345678);part(b+446,128,129,2048,8253440);part(b+462,0,239,8255488,131072);b[510]=85;b[511]=170;
    write_at(disk,b,sizeof b,0);memset(b,0,sizeof b);
    part(b+446,128,129,2080,262144);part(b+462,0,129,264224,131072);part(b+478,0,129,395296,7860192);b[510]=85;b[511]=170;
    write_at(disk,b,sizeof b,UINT64_C(1048576));memset(b,0,sizeof b);
    mfs(disk,2080,262144);mfs(disk,264224,131072);mfs(disk,395296,7860192);
    b[12]=2;b[13]=1;le32(b+32,131072);le32(b+36,1009);memcpy(b+82,"FAT32   ",8);b[510]=85;b[511]=170;
    write_at(esp,b,sizeof b,0);write_at(disk,b,sizeof b,ESP_START);
    unsigned char end=0x5a;write_at(esp,&end,1,ESP_BYTES-1);write_at(disk,&end,1,ESP_START+ESP_BYTES-1);
    return close(disk)||close(esp);
}
C
${CC:-cc} -std=c99 -Wall -Wextra -Werror "$work/fixture.c" -o "$work/fixture"
disk=$work/sata.img; esp=$work/esp.img
fresh() { "$work/fixture" "$disk" "$esp"; }
byte() { printf '%b' "$3" | dd of="$1" bs=1 seek="$2" conv=notrunc 2>/dev/null; }
passed=0
accept() {
    sh "$check" "$@" > "$work/result" 2>&1 || { cat "$work/result" >&2; exit 1; }
    grep -Fx 'PASS: installed SATA outer/nested MINIX partitions, MFS root/home/usr metadata and complete current-release ESP bytes verified (not a boot test)' "$work/result" >/dev/null
    passed=$((passed+1))
}
reject() {
    name=$1; shift
    if sh "$check" "$@" > "$work/result" 2>&1; then echo "Accepted invalid $name" >&2; exit 1; fi
    if grep -q '^PASS:' "$work/result"; then echo "False success marker for $name" >&2; exit 1; fi
    passed=$((passed+1)); printf 'PASS: rejected %s\n' "$name"
}
fresh; accept "$disk" "$esp"
# Previous consumer accepted any nonempty regular file with a valid archive
# digest; this 3 byte case now fails. Also exercise actual raw metadata.
printf abc > "$work/tiny"
reject tiny "$work/tiny" "$esp"
for spec in 'zero-signature disk 440 \000\000\000\000' 'inactive-minix disk 446 \000' 'wrong-minix-type disk 450 \007' 'bad-minix-length disk 458 \001' 'wrong-esp-type disk 466 \013' 'wrong-esp-start disk 470 \001' 'wrong-esp-size disk 474 \001' 'extra-primary disk 478 \001' 'bad-mbr-signature disk 511 \000' 'bad-nested-signature disk 1049087 \000' 'wrong-root-base disk 1049030 \000' 'wrong-root-length disk 1049034 \001' 'wrong-home-type disk 1049042 \000' 'wrong-home-length disk 1049050 \001' 'wrong-usr-end disk 1049066 \001' 'extra-nested disk 1049070 \001' 'bad-fat-magic esp 82 \000' 'bad-fat-total esp 32 \001' 'bad-fat-sector-size esp 12 \001'; do
    set -- $spec; name=$1; target=$2; offset=$3; value=$4
    fresh
    case $target in disk) byte "$disk" "$offset" "$value";; esp) byte "$esp" "$offset" "$value";; esac
    reject "$name" "$disk" "$esp"
done
# The old checker could accept empty data partitions. Require genuine
# MFS V3 geometry, root allocation and minimal directory structure.
base=$((2080 * 512))
for spec in 'missing-root-mfs 1048 \000' 'wrong-blocksize 1052 \000\002' 'wrong-zone-count 1044 \001' 'wrong-imap 1030 \000' 'wrong-first-zone 1034 \001' 'unsupported-flags 1039 \001' 'wrong-root-mode 16385 \000' 'wrong-root-links 16386 \001' 'wrong-root-size 16392 \001' 'wrong-root-zone 16408 \000\200\000\000' 'root-unallocated 8192 \001' 'zone-unallocated 12288 \001' 'missing-dot 24580 \000' 'missing-dotdot 24644 \000'; do
    set -- $spec
    name=$1; offset=$2; value=$3
    fresh; byte "$disk" "$((base + offset))" "$value"; reject "$name" "$disk" "$esp"
done
for start in 264224 395296; do
    fresh; byte "$disk" "$((start * 512 + 1048))" '\000'
    reject "missing-mfs-$start" "$disk" "$esp"
done
# Optional independent evidence against the actual host-built MINIX
# mkfs.mfs executable; it formats only the freshly generated inert file.
if [ -n "${MFS_MKFS:-}" ]; then
    [ -x "$MFS_MKFS" ] || exit 1
    fresh
    for part in '2080 262144' '264224 131072' '395296 7860192'; do
        set -- $part
        "$MFS_MKFS" -t -B 4096 -I "$(($1 * 512))" -b "$(($2 / 8))" "$disk" > "$work/mkfs.log" || { cat "$work/mkfs.log" >&2; exit 1; }
    done
    accept "$disk" "$esp"
    echo 'PASS: actual host MINIX mkfs.mfs generated all three MFS V3 filesystems'
fi
fresh; byte "$disk" "$((8255488 * 512 + 67108864 - 1))" '\001'; reject final-esp-byte "$disk" "$esp"
fresh; byte "$esp" "$((67108864-1))" '\002'; reject stale-release-esp "$disk" "$esp"
fresh; truncate -s 67108863 "$esp"; reject short-esp "$disk" "$esp"
fresh; ln -s "$disk" "$work/disk-link"; reject symlink "$work/disk-link" "$esp"
# Real command status failures must not be hidden even if the entire
# expected output was actually produced before a tool returned nonzero.
real_dd=$(command -v dd); real_od=$(command -v od)
mkdir "$work/bin"
cat > "$work/bin/dd" <<EOF_DD
#!/bin/sh
"$real_dd" "\$@" || exit \$?
exit 42
EOF_DD
chmod +x "$work/bin/dd"
fresh; PATH="$work/bin:$PATH" reject dd-producer-failure "$disk" "$esp"
rm "$work/bin/dd"
cat > "$work/bin/od" <<EOF_OD
#!/bin/sh
"$real_od" "\$@" || exit \$?
exit 42
EOF_OD
chmod +x "$work/bin/od"
PATH="$work/bin:$PATH" reject od-producer-failure "$disk" "$esp"
rm "$work/bin/od"
# Two independently built profiles may share valid FAT layout but different
# bytes. The USB sidecar is the exact source for this disk, not the ISO.
fresh
cp "$esp" "$work/alternate-esp.img"
byte "$work/alternate-esp.img" "$((67108864-1))" '\003'
accept "$disk" "$esp"
reject different-console-profile "$disk" "$work/alternate-esp.img"
# Exercise exact release extraction and verification wrapper. Prefer a real
# tiny fixture ISO if local xorriso is present; otherwise mock extraction
# only, with the exact current release path and checked exit status.
if command -v xorriso >/dev/null 2>&1; then
    mkdir -p "$work/iso-tree/usr/i386/binary"
    cp "$esp" "$work/iso-tree/usr/i386/binary/uefi-esp.img"
    xorriso -as mkisofs -R -o "$work/release.iso" "$work/iso-tree" >/dev/null 2>&1
    accept --iso "$disk" "$work/release.iso"
    reject wrong-architecture --iso --arch amd64 "$disk" "$work/release.iso"
    mkdir -p "$work/amd64-tree/usr/amd64/binary"
    cp "$esp" "$work/amd64-tree/usr/amd64/binary/uefi-esp.img"
    xorriso -as mkisofs -R -o "$work/amd64.iso" "$work/amd64-tree" >/dev/null 2>&1
    accept --iso --arch amd64 "$disk" "$work/amd64.iso"
    reject no-i386-fallback --iso "$disk" "$work/amd64.iso"
    cp "$work/alternate-esp.img" "$work/iso-tree/usr/i386/binary/uefi-esp.img"
    xorriso -as mkisofs -R -o "$work/alternate.iso" "$work/iso-tree" >/dev/null 2>&1
    reject usb-disk-with-iso-profile --iso "$disk" "$work/alternate.iso"
    accept "$disk" "$esp"
else
    printf iso > "$work/release.iso"
    cat > "$work/bin/xorriso" <<'EOF_XORRISO'
#!/bin/sh
[ "$#" = 9 ] && [ "$1" = -abort_on ] && [ "$2" = FAILURE ] && [ "$3" = -osirrox ] && [ "$4" = on ] && [ "$5" = -indev ] && [ "$6" = "$FIXTURE_ISO" ] && [ "$7" = -extract ] && [ "$8" = "/usr/${FIXTURE_ARCH:-i386}/binary/uefi-esp.img" ] || exit 3
cp "$FIXTURE_ESP" "$9" || exit 4
exit "${FIXTURE_XORRISO_FAIL:-0}"
EOF_XORRISO
    chmod +x "$work/bin/xorriso"
    export FIXTURE_ISO="$work/release.iso" FIXTURE_ESP="$esp" XORRISO="$work/bin/xorriso"
    accept --iso "$disk" "$work/release.iso"
    reject wrong-architecture --iso --arch amd64 "$disk" "$work/release.iso"
    FIXTURE_ARCH=amd64 accept --iso --arch amd64 "$disk" "$work/release.iso"
    FIXTURE_ARCH=amd64 reject no-i386-fallback --iso "$disk" "$work/release.iso"
    FIXTURE_ESP="$work/alternate-esp.img" reject usb-disk-with-iso-profile --iso "$disk" "$work/release.iso"
    accept "$disk" "$esp"
    FIXTURE_XORRISO_FAIL=23 reject extractor-producer-failure --iso "$disk" "$work/release.iso"
    echo 'NOTE: xorriso unavailable; extraction protocol mocked, raw comparison real'
fi
reject unknown-architecture --iso --arch x86_64 "$disk" "$work/release.iso"
reject invalid-architecture --iso --arch ../i386 "$disk" "$work/release.iso"
printf 'PASS: %s installed SATA evidence controls\n' "$passed"
