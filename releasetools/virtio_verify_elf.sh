# Sourced by the host-only VirtIO qualification scripts. Preserve the
# actual inspector status (POSIX sh pipeline status would hide failure).
verify_elf()
(
    object=$1
    bits=$2
    machine=$3
    header=$(LC_ALL=C "${READELF:-readelf}" -h "$object") || exit $?
    LC_ALL=C grep -Eq "^[[:space:]]*Class:[[:space:]]+ELF$bits[[:space:]]*$" <<EOF_HEADER || exit 1
$header
EOF_HEADER
    LC_ALL=C grep -Eq "^[[:space:]]*Machine:[[:space:]]+$machine[[:space:]]*$" <<EOF_HEADER || exit 1
$header
EOF_HEADER
    LC_ALL=C grep -Eq '^[[:space:]]*Type:[[:space:]]+REL([[:space:]]|$)' <<EOF_HEADER
$header
EOF_HEADER
)
