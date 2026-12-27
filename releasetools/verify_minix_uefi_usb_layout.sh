#!/bin/sh
# Validate the raw UEFI-only USB layout emitted by build_minix_uefi_usb.sh.
# No mounting, filesystem traversal, device access or boot qualification.
set -eu
[ "$#" -eq 1 ] || { echo "usage: $0 RAW_UEFI_USB_IMAGE" >&2; exit 2; }
image=$1
[ -f "$image" ] && [ -r "$image" ] || {
    echo 'Expected a readable regular UEFI USB image file' >&2; exit 2;
}
size=$(LC_ALL=C wc -c < "$image") || exit 1
mbr=$(LC_ALL=C od -An -v -tu1 -N 512 < "$image") || exit 1
# The builder always starts its sole FAT32 ESP at sector 2048.
LC_ALL=C awk -v size="$size" '
    {
        for (i=1; i<=NF; i++) {
            if ($i !~ /^[0-9]+$/ || $i>255 || n>=512) bad=1
            byte[n++]=$i+0
        }
    }
    function le32(p) {
        return byte[p]+256*byte[p+1]+65536*byte[p+2]+16777216*byte[p+3]
    }
    END {
        count=le32(458)
        if (bad || n!=512 || byte[510]!=85 || byte[511]!=170 ||
            byte[446]!=0 || byte[450]!=239 || le32(454)!=2048 ||
            count==0 || count>=4294965248 || size!=(2048+count)*512) exit 1
        for (i=0; i<446; i++) if (byte[i]!=0) exit 1
        for (i=462; i<510; i++) if (byte[i]!=0) exit 1
    }
' <<EOF_MBR || { echo 'Invalid UEFI USB image MBR or ESP extent' >&2; exit 1; }
$mbr
EOF_MBR
# Read the ESP boot sector only after checking the exact MBR and extent.
# FAT32 identification, signature and hidden sectors match the builder.
bpb=$(LC_ALL=C od -An -v -tu1 -j 1048576 -N 512 < "$image") || exit 1
LC_ALL=C awk '
    {
        for (i=1; i<=NF; i++) {
            if ($i !~ /^[0-9]+$/ || $i>255 || n>=512) bad=1
            byte[n++]=$i+0
        }
    }
    function le32(p) {
        return byte[p]+256*byte[p+1]+65536*byte[p+2]+16777216*byte[p+3]
    }
    END {
        if (bad || n!=512 || byte[510]!=85 || byte[511]!=170 ||
            le32(28)!=2048 || byte[11]!=0 || byte[12]!=2 ||
            byte[82]!=70 || byte[83]!=65 || byte[84]!=84 || byte[85]!=51 ||
            byte[86]!=50 || byte[87]!=32 || byte[88]!=32 || byte[89]!=32) exit 1
    }
' <<EOF_BPB || { echo 'Invalid UEFI USB FAT32 boot sector' >&2; exit 1; }
$bpb
EOF_BPB
printf '%s\n' 'PASS: UEFI USB MBR, ESP extent and FAT32 boot sector verified (not a boot test)'
