#!/bin/sh
# Validate the read-only raw image layout emitted by x86_usbimage.sh.
# This is not a filesystem check, a boot test or hardware qualification.
set -eu
[ "$#" -eq 1 ] || { echo "usage: $0 RAW_BIOS_IMAGE" >&2; exit 2; }
image=$1
[ -f "$image" ] && [ -r "$image" ] || {
    echo 'Expected a readable regular BIOS image file' >&2; exit 2;
}
# Read no more than one sector, and check the actual inspector status.
# The file size and little-endian uint32 fields fit exactly in awk's
# integer-representable range, even when the script runs on i386.
size=$(LC_ALL=C wc -c < "$image") || exit 1
mbr=$(LC_ALL=C od -An -v -tu1 -N 512 < "$image") || exit 1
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
        if (bad || n!=512 || byte[510]!=85 || byte[511]!=170 ||
            byte[446]!=128 || byte[450]!=129 || le32(454)!=32 ||
            le32(458)==0 || size!=(32+le32(458))*512) exit 1
        bootcode=0
        for (i=0; i<440; i++) if (byte[i]!=0) bootcode=1
        if (!bootcode) exit 1
        for (i=462; i<510; i++) if (byte[i]!=0) exit 1
    }
' <<EOF_MBR || { echo 'Invalid BIOS USB image MBR or partition extent' >&2; exit 1; }
$mbr
EOF_MBR
printf '%s\n' 'PASS: BIOS USB image MBR and partition extent verified (not a boot test)'
