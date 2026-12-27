#!/bin/sh
# Independent host evidence for the clean 4 GiB setup -E CI installation.
# No mounting, host device access or inference of successful guest boot.
set -eu
case $# in
2) image=$1; source=$2; mode=esp;;
3) [ "$1" = --iso ] || exit 2; image=$2; source=$3; mode=iso;;
*) echo "usage: $0 [--iso] INSTALLED_SATA_IMAGE EXPECTED_ESP_OR_RELEASE_ISO" >&2; exit 2;;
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
work=$(mktemp -d "${TMPDIR:-/tmp}/minix-sata-evidence.XXXXXX")
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
expected=$source
if [ "$mode" = iso ]; then
    # Same exact Rock Ridge path as build_minix_uefi_iso.sh and setup -E.
    "${XORRISO:-xorriso}" -abort_on FAILURE -osirrox on -indev "$source" \
        -extract /usr/i386/binary/uefi-esp.img "$work/expected.img" >/dev/null ||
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
# Read entire target ESP and compare exact current ISO payload. Check
# producer status before using output (no false success via a pipeline).
[ "$((esp_start % 128))" -eq 0 ] || exit 1
LC_ALL=C dd if="$image" of="$work/readback.img" bs=65536 skip="$((esp_start / 128))" count=1024 2>"$work/dd.log" || { cat "$work/dd.log" >&2; exit 1; }
read_size=$(LC_ALL=C wc -c < "$work/readback.img") || exit 1
[ "$read_size" -eq 67108864 ] || fail 'Short installed-ESP readback'
cmp -s "$expected" "$work/readback.img" || fail 'Installed SATA ESP differs from current release payload'
printf '%s\n' 'PASS: installed SATA outer/nested MINIX partitions and complete current-release ESP bytes verified (not a boot test)'
