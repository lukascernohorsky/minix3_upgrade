#!/bin/sh
# Independent host evidence for the clean 4 GiB setup -E CI installation.
# No mounting, host device access or inference of successful guest boot.
set -eu
arch=i386
case $# in
2) image=$1; source=$2; mode=esp;;
3) [ "$1" = --iso ] || exit 2; image=$2; source=$3; mode=iso;;
5) [ "$1" = --iso ] && [ "$2" = --arch ] || exit 2
   case "$3" in i386|amd64) arch=$3;; *) exit 2;; esac
   image=$4; source=$5; mode=iso;;
*) echo "usage: $0 [--iso [--arch i386|amd64]] INSTALLED_SATA_IMAGE EXPECTED_ESP_OR_RELEASE_ISO" >&2; exit 2;;
esac
fail() { echo "$*" >&2; exit 1; }
regular() { [ -f "$1" ] && [ ! -L "$1" ] && [ -r "$1" ]; }
regular "$image" && regular "$source" || fail 'Expected readable regular image files (not symlinks or devices)'
size=$(LC_ALL=C wc -c < "$image") || exit 1
[ "$size" -eq 4294967296 ] || fail 'Unexpected installed CI SATA size; expected 4 GiB'
# setup -E outer layout: 1 MiB spare either end, active 0x81 then
# adjacent 64 MiB 0xef. Installer writes a nonzero disk signature.
mbr=$(LC_ALL=C od -An -v -tu1 -N 512 < "$image") || exit 1
esp_start=$(LC_ALL=C awk '
    {for(i=1;i<=NF;i++){if($i !~ /^[0-9]+$/ || $i>255 || n>=512) bad=1; b[n++]=$i+0}}
    function le32(p){return b[p]+256*b[p+1]+65536*b[p+2]+16777216*b[p+3]}
    END {
        if(bad||n!=512||b[510]!=85||b[511]!=170||!le32(440)||
            b[446]!=128||b[450]!=129||le32(454)!=2048||le32(458)!=8253440||
            b[462]!=0||b[466]!=239||le32(470)!=8255488||le32(474)!=131072) exit 1
        for(i=478;i<510;i++) if(b[i]!=0) exit 1
        printf "%.0f\n",le32(470)
    }' <<EOF_MBR
$mbr
EOF_MBR
) || fail 'Invalid installed MINIX/EFI primary partition layout or disk signature'
# The actual install prompt requests 64 MiB /home, setup uses 128 MiB
# root and 32 bootstrap sectors. partition writes absolute sector offsets.
sub=$(LC_ALL=C od -An -v -tu1 -j 1048576 -N 512 < "$image") || exit 1
LC_ALL=C awk '
    {for(i=1;i<=NF;i++){if($i !~ /^[0-9]+$/ || $i>255 || n>=512) bad=1; b[n++]=$i+0}}
    function le32(p){return b[p]+256*b[p+1]+65536*b[p+2]+16777216*b[p+3]}
    function part(p,active,start,count){return b[p]==active&&b[p+4]==129&&le32(p+8)==start&&le32(p+12)==count}
    END {
        if(bad||n!=512||b[510]!=85||b[511]!=170||
            !part(446,128,2080,262144)||!part(462,0,264224,131072)||
            !part(478,0,395296,7860192)) exit 1
        for(i=494;i<510;i++) if(b[i]!=0) exit 1
    }' <<EOF_SUB || fail 'Invalid nested MINIX root/home/usr partition layout'
$sub
EOF_SUB
# The clean setup CI uses default 4 KiB MFS V3 on all three partitions.
# This is a bounded metadata check, not fsck or a general filesystem parser.
# Disk layout follows minix/usr.sbin/mkfs.mfs/v3/{super.h,type.h,mfsdir.h}
# and minix/fs/mfs/super.c. Read only the superblock, root inode, its
# allocation bits and the first two root directory entries.
verify_mfs() {
    label=$1; base=$2; extent=$3
    bytes=$((base * 512))
    super=$(LC_ALL=C od -An -v -tu1 -j "$((bytes + 1024))" -N 1024 < "$image") || return 1
    geometry=$(LC_ALL=C awk -v blocks="$((extent / 8))" '
        { for(i=1;i<=NF;i++){if($i !~ /^[0-9]+$/ || $i>255 || n>=1024) bad=1; b[n++]=$i+0} }
        function u16(p){return b[p]+256*b[p+1]}
        function u32(p){return u16(p)+65536*u16(p+2)}
        function ceildiv(a,d){return int((a+d-1)/d)}
        END {
            ninodes=u32(0); imap=u16(6); zmap=u16(8);
            first=u16(10); zones=u32(20); blocksize=u16(28);
            inodeblock=2+imap+zmap; data=inodeblock+ceildiv(ninodes,64);
            if(bad||n!=1024||u16(24)!=19802||blocksize!=4096||
                u16(12)!=0||b[30]!=0||b[15]!=0||
                ninodes<1||zones!=blocks||imap<1||imap>32767||zmap<1||zmap>32767||
                imap!=ceildiv(ninodes+1,32768)||zmap!=ceildiv(zones,32768)||
                first!=(data>65535?0:data)||data<=4||data>=zones||
                u32(16)<128||u32(16)>2147483647) exit 1
            printf "%.0f %.0f %.0f %.0f\n",inodeblock,data,zones,imap
        }' <<EOF_SUPER
$super
EOF_SUPER
    ) || return 1
    # Values came from a fixed four-integer output after successful checks.
    read -r inodeblock first zones imap <<EOF_GEO
$geometry
EOF_GEO
    inode=$(LC_ALL=C od -An -v -tu1 -j "$((bytes + inodeblock * 4096))" -N 64 < "$image") || return 1
    rootzone=$(LC_ALL=C awk -v first="$first" -v zones="$zones" '
        { for(i=1;i<=NF;i++){if($i !~ /^[0-9]+$/ || $i>255 || n>=64) bad=1; b[n++]=$i+0} }
        function u16(p){return b[p]+256*b[p+1]}
        function u32(p){return u16(p)+65536*u16(p+2)}
        END {
            size=u32(8); zone=u32(24)
            if(bad||n!=64||int(u16(0)/4096)!=4||u16(2)<2||size<128||
                size%64||size>zones*4096||zone<first||zone>=zones) exit 1
            printf "%.0f\n",zone
        }' <<EOF_INODE
$inode
EOF_INODE
    ) || return 1
    # Bitmap bit zero is reserved, inode 1 is allocated; the zone bitmap
    # numbers data zones from first-1. Read only the byte that contains the
    # root's allocation bit rather than traversing arbitrary metadata.
    imapbyte=$(LC_ALL=C od -An -v -tu1 -j "$((bytes + 8192))" -N 1 < "$image") || return 1
    bit=$((rootzone - first + 1))
    zmapbyte=$(LC_ALL=C od -An -v -tu1 -j "$((bytes + (2 + imap) * 4096 + bit / 8))" -N 1 < "$image") || return 1
    LC_ALL=C awk -v ib="$imapbyte" -v zb="$zmapbyte" -v bit="$((bit % 8))" '
        BEGIN {
            if(ib !~ /^[[:space:]]*[0-9]+[[:space:]]*$/ ||
                zb !~ /^[[:space:]]*[0-9]+[[:space:]]*$/ ||
                ib+0>255||zb+0>255||ib%4!=3||int(zb/(2^bit))%2!=1) exit 1
        }' || return 1
    dir=$(LC_ALL=C od -An -v -tu1 -j "$((bytes + rootzone * 4096))" -N 128 < "$image") || return 1
    LC_ALL=C awk '
        { for(i=1;i<=NF;i++){if($i !~ /^[0-9]+$/ || $i>255 || n>=128) bad=1; b[n++]=$i+0} }
        function u32(p){return b[p]+256*b[p+1]+65536*b[p+2]+16777216*b[p+3]}
        END {
            if(bad||n!=128||u32(0)!=1||u32(64)!=1||
                b[4]!=46||b[5]!=0||b[68]!=46||b[69]!=46||b[70]!=0) exit 1
        }' <<EOF_DIR || return 1
$dir
EOF_DIR
    printf 'MFS V3 %s: %s blocks, root inode and directory entries verified\n' "$label" "$zones"
}
verify_mfs / 2080 262144 || fail 'Invalid installed root MFS V3 metadata'
verify_mfs /home 264224 131072 || fail 'Invalid installed /home MFS V3 metadata'
verify_mfs /usr 395296 7860192 || fail 'Invalid installed /usr MFS V3 metadata'
work=$(mktemp -d "${TMPDIR:-/tmp}/minix-sata-evidence.XXXXXX")
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
expected=$source
if [ "$mode" = iso ]; then
    # Same exact Rock Ridge path as build_minix_uefi_iso.sh and setup -E.
    "${XORRISO:-xorriso}" -abort_on FAILURE -osirrox on -indev "$source" \
        -extract "/usr/$arch/binary/uefi-esp.img" "$work/expected.img" >/dev/null ||
        fail 'Cannot extract installed ESP payload from current release ISO'
    expected=$work/expected.img
fi
regular "$expected" || fail 'Missing regular installed-ESP source'
expected_size=$(LC_ALL=C wc -c < "$expected") || exit 1
[ "$expected_size" -eq 67108864 ] || fail 'Unexpected installed-ESP source size'
# Standalone FAT payload: hidden-sector field need not equal target LBA.
bpb=$(LC_ALL=C od -An -v -tu1 -N 512 < "$expected") || exit 1
LC_ALL=C awk '
    {for(i=1;i<=NF;i++){if($i !~ /^[0-9]+$/ || $i>255 || n>=512) bad=1; b[n++]=$i+0}}
    function le32(p){return b[p]+256*b[p+1]+65536*b[p+2]+16777216*b[p+3]}
    END {
        if(bad||n!=512||b[510]!=85||b[511]!=170||b[11]!=0||b[12]!=2||b[13]!=1||
           b[17]!=0||b[18]!=0||b[19]!=0||b[20]!=0||b[22]!=0||b[23]!=0||
           le32(32)!=131072||!le32(36)||
           b[82]!=70||b[83]!=65||b[84]!=84||b[85]!=51||b[86]!=50||b[87]!=32||b[88]!=32||b[89]!=32) exit 1
    }' <<EOF_BPB || fail 'Invalid FAT32 installed-ESP boot record'
$bpb
EOF_BPB
# Read entire target ESP and compare exact current installer payload. Check
# producer status before using output (no false success via a pipeline).
[ "$((esp_start % 128))" -eq 0 ] || exit 1
LC_ALL=C dd if="$image" of="$work/readback.img" bs=65536 skip="$((esp_start / 128))" count=1024 2>"$work/dd.log" || { cat "$work/dd.log" >&2; exit 1; }
read_size=$(LC_ALL=C wc -c < "$work/readback.img") || exit 1
[ "$read_size" -eq 67108864 ] || fail 'Short installed-ESP readback'
cmp -s "$expected" "$work/readback.img" || fail 'Installed SATA ESP differs from current release payload'
printf '%s\n' 'PASS: installed SATA outer/nested MINIX partitions, MFS root/home/usr metadata and complete current-release ESP bytes verified (not a boot test)'
