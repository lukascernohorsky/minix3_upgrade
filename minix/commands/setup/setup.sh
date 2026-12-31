#!/bin/sh
#
#	setup 4.1 - install a MINIX distribution	
#
# Changes:
#    Aug     2005   robustness checks and beautifications  (Jorrit N. Herder)
#    Jul     2005   extended with autopart and networking  (Ben Gras)
#    Dec 20, 1994   created  (Kees J. Bot)
#						

ROOTMB=128
ROOTSECTS="`expr $ROOTMB '*' 1024 '*' 2`"
BOOTXXSECTS=32
if [ -z "$FSTYPE" ]
then	FSTYPE=mfs
fi

PATH=/bin:/sbin:/usr/bin:/usr/sbin
export PATH


usage()
{
    cat >&2 <<'EOF'
Usage:	setup		# Install a skeleton system on the hard disk.
	setup -E /dev/c0dN # UEFI on a dedicated empty IDE/SATA disk (N=0..7, as supported by the driver).
	setup -U /dev/c0dN # Reinstall on an existing native UEFI MINIX disk.
	setup -G /dev/c0dN # Fresh UEFI/GPT install on a dedicated empty disk.
	setup /usr	# Install the rest of the system (binaries or sources).

	# To install from other things then floppies:

	fetch -q -o - http://... | setup /usr	# Read from a web site.
	fetch -q -o - ftp://... | setup /usr	# Read from an FTP site.
	mtools copy c0d0p0:... - | setup /usr	# Read from the C: drive.
	dosread c0d0p0 ... | setup /usr		# Likewise if no mtools.
EOF
    exit 1
}

warn() 
{
  echo -e "\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b ! $1"
}

check_mbr()
{
	# check for potential problems with old mbr.
	disk=`echo -n "/dev/$primary" | sed 's/p[0-3]//'`
	minix_primaries=`echo -n "" | fdisk "$disk" | grep "MINIX" | wc -l`
	if [ "$minix_primaries" -gt 1 ]
	then
		# old mbr + bootxx will not work with several partitions of
		# the same type.
		dd if=/usr/mdec/mbr of=temp_mbr_netbsd bs=1 count=440 2>/dev/null
		dd if="$disk" bs=1 count=440 2>/dev/null | cmp - temp_mbr_netbsd >/dev/null
		if [ "$?" -ne 0 ]
		then
			echo ""
			echo "Warning: you have MBR which doesn't support multiple MINIX 3 partitions!"
			echo "You will be able to boot from the first one only!"
			echo -n "Do you want to install new MBR into $disk? [Y] "
			read -r ok || exit 1
			if [ "$ok" = Y -o "$ok" = y -o "$ok" = "" ]
			then
				installboot_nbsd -m "$disk" /usr/mdec/mbr >/dev/null
			fi
		fi
		rm temp_mbr_netbsd
	fi

}

# Only whole disks supported by the installed EFI profile.
uefi_disk=
uefi_mode=
uefi_gpt=no
uefi_backup=
while getopts 'E:U:G:' opt; do
    case "$opt" in
      E|U|G) [ -z "$uefi_mode" ] || usage
         uefi_mode=$opt
         [ "$opt" != G ] || uefi_gpt=yes
         case "$OPTARG" in
             /dev/c0d[0-7]) uefi_disk=$OPTARG ;;
             *) usage ;;
         esac ;;
      *) usage ;;
    esac
done
shift $((OPTIND - 1))

# hw.machine is supplied by the native MIB; do not guess from media
# contents, a host CPU alias, or an environment override.
setup_media_arch()
(
    machine=$(uname -m) || exit 1
    case "$machine" in
        i386|amd64) printf '%s\n' "$machine" ;;
        *) echo "Unsupported MINIX installation architecture: $machine" >&2; exit 1 ;;
    esac
)

setup_arch=$(setup_media_arch) || exit 1
# Temporary qualification gate: AMD64 can boot through BIOS, but the
# native BIOS loader/installed-disk path is not yet qualified. Never fall
# through to the i386 BIOS installer until that path has been verified.
if [ "$setup_arch" = amd64 ] && [ -z "$uefi_mode" ]; then
    echo "AMD64 BIOS installation is not yet qualified; select an explicit UEFI mode (-E, -G or -U)." >&2
    exit 1
fi
uefi_payload=/$setup_arch/binary/uefi-esp.img
uefi_esp_sectors=131072
uefi_esp_blocks=1024    # 64 MiB in 64 KiB blocks

setup_mount_table()
(
    disk=$1
    table=$2
    # ProcFS prints the live mounts. An empty listing (for example after
    # getvfsstat fails) is not evidence that the disk is unmounted.
    awk -v disk="$disk" '
        $2 == "on" && $3 == "/" && $4 == "type" { root = 1 }
        disk != "" && $1 ~ ("^" disk "(p[0-3](s[0-3])?)?$") { print $1 }
        END { if (!root) exit 1 }
    ' "$table" || {
        echo "Setup cannot verify the live mount table in $table." >&2
        exit 1
    }
)

uefi_disk_is_unmounted()
{
    # Never unmount someone else's filesystems to take ownership of a disk.
    mounted=$(setup_mount_table "$uefi_disk" /proc/mounts) || return 1
    if [ -n "$mounted" ]; then
        echo "UEFI setup refuses a mounted target disk." >&2
        return 1
    fi
}

# Compare a fixed-size raw region without hiding errors from dd behind cmp.
# POSIX sh has no pipefail; a one-line status file avoids buffering a second
# copy of the large ESP in the installer's RAM root.
uefi_compare_region()
{
    (
        device=$1 expected=$2 block=$3 blocks=$4 offset=${5:-0}
        [ -f "$expected" ] &&
            [ "$(stat -f %z "$expected")" = "$((block * blocks))" ] || exit 1
        read_status=$(mktemp /tmp/setup-efi-read.XXXXXX) || exit 1
        trap 'rm -f "$read_status"' EXIT
        trap 'exit 1' HUP INT TERM
        if (dd if="$device" bs="$block" skip="$offset" count="$blocks" 2>/dev/null &&
            printf '%s\n' ok >"$read_status") | cmp -s - "$expected"; then
            [ "$(cat "$read_status")" = ok ]
        else
            exit 1
        fi
    )
}

uefi_disk_is_empty()
{
    uefi_disk_is_unmounted || return 1
    if ! { uefi_compare_region "$uefi_disk" "$uefi_zero" 512 128 &&
        uefi_compare_region "$uefi_disk" "$uefi_zero" 512 128 "$((uefi_disk_sectors - 128))"; }; then
        echo "UEFI setup refuses an unreadable or non-empty partition table." >&2
        return 1
    fi
}

# Patch a copy of the complete sector. Block drivers may reject unaligned
# writes. Only the four MBR disk signature bytes at offset 440 may change.
uefi_disk_signature()
(
    disk=$1
    tmp=$2
    dd if="$disk" of="$tmp/mbr" bs=512 count=1 2>/dev/null || exit 1
    [ "$(stat -f %z "$tmp/mbr")" = 512 ] || exit 1
    dd if=/dev/urandom of="$tmp/id" bs=4 count=1 2>/dev/null || exit 1
    [ "$(stat -f %z "$tmp/id")" = 4 ] || exit 1
    dd if=/dev/zero of="$tmp/nullid" bs=4 count=1 2>/dev/null || exit 1
    if cmp -s "$tmp/id" "$tmp/nullid"; then exit 1; fi
    dd if="$tmp/id" of="$tmp/mbr" bs=1 seek=440 conv=notrunc 2>/dev/null || exit 1
    dd if="$tmp/mbr" of="$disk" bs=512 count=1 conv=notrunc 2>/dev/null || exit 1
    uefi_compare_region "$disk" "$tmp/mbr" 512 1
)

uefi_partition_target()
(
    uefi_disk_sectors=$(devsize "$uefi_disk") || exit 1
    case "$uefi_disk_sectors" in ''|*[!0-9]*) exit 1 ;; esac
    # Keep both partitions MiB-aligned, with a MiB spare at each end.
    [ "$uefi_disk_sectors" -le 2147483647 ] || exit 1
    minix_sectors=$((uefi_disk_sectors / 2048 * 2048 - uefi_esp_sectors - 4096))
    if [ "$minix_sectors" -lt "$((TOTALMB * 2048))" ]; then
        echo "The UEFI target is too small for MINIX and its EFI partition." >&2
        exit 1
    fi
    uefi_tmp=$(mktemp -d /tmp/setup-uefi.XXXXXX) || exit 1
    trap 'rm -rf "$uefi_tmp"' EXIT
    trap 'exit 1' HUP INT TERM
    uefi_zero=$uefi_tmp/zero
    dd if=/dev/zero of="$uefi_zero" bs=65536 count=1 2>/dev/null || exit 1
    uefi_disk_is_empty || exit 1
    echo "UEFI setup will write MINIX and EFI partitions to $uefi_disk."
    echo "Use only a dedicated blank disk. Existing data on that disk will be lost."
    printf 'Type %s to confirm: ' "$uefi_disk"
    if ! read -r confirm || [ "$confirm" != "$uefi_disk" ]; then
        echo "UEFI setup cancelled: target disk was not confirmed." >&2
        exit 1
    fi
    uefi_disk_is_empty || exit 1
    partition -m "$uefi_disk" 2048 "81:${minix_sectors}*" "EF:$uefi_esp_sectors" || exit 1
    uefi_disk_signature "$uefi_disk" "$uefi_tmp" || exit 1
    # Opening the devices again lets the disk driver reread the MBR.
    [ "$(devsize "${uefi_disk}p0")" = "$minix_sectors" ] &&
        [ "$(devsize "${uefi_disk}p1")" = "$uefi_esp_sectors" ]
)

# GPT metadata can represent >2 TiB, but the first installer profile
# intentionally retains the proven <=2^31-1 sector cap until mkfs and
# filesystem I/O have been exercised with larger guest disks.
uefi_gpt_initial()
(
    command -v gptsetup >/dev/null || exit 1
    sectors=$(devsize "$uefi_disk") || exit 1
    case "$sectors" in ''|*[!0-9]*) exit 1 ;; esac
    [ "${#sectors}" -le 10 ] && [ "$sectors" -le 2147483647 ] || {
        echo "GPT installation on disks above the current filesystem test limit is not enabled." >&2
        exit 1
    }
    sizes=$(gptsetup plan "$uefi_disk" "$ROOTMB" 17 "$((TOTALMB - ROOTMB))") || exit 1
    set -- $sizes
    [ "$#" -eq 4 ] || exit 1
    for n do
        case "$n" in ''|*[!0-9]*) exit 1 ;; esac
        [ "${#n}" -le 10 ] && [ "$n" -gt 0 ] && [ "$n" -le "$sectors" ] || exit 1
    done
    [ "$1" = "$uefi_esp_sectors" ] && [ "$2" = "$ROOTSECTS" ] || exit 1
    total=$(($2 + $3 + $4))
    [ "$total" -le "$sectors" ] || exit 1
    printf '%s\n' "$total"
)

# Validate the actual partition minors after closing the whole-disk writer.
# This catches a stale partition map or an unexpected blockdriver geometry
# before mkfs receives any device paths.
uefi_gpt_minors()
(
    [ "$#" -eq 5 ] || exit 1
    disk=$1
    shift
    for minor in 0 1 2 3; do
        case "$1" in ''|*[!0-9]*) exit 1 ;; esac
        [ "$1" -gt 0 ] && [ "$(devsize "${disk}p$minor")" = "$1" ] || exit 1
        shift
    done
)

uefi_gpt_create()
(
    uefi_disk_is_unmounted || exit 1
    plan=$(gptsetup plan "$uefi_disk" "$ROOTMB" "$gpt_home_mb" "$((TOTALMB - ROOTMB))") || exit 1
    set -- $plan
    [ "$#" -eq 4 ] && [ "$1" = "$uefi_esp_sectors" ] &&
        [ "$2" = "$ROOTSECTS" ] && [ "$3" = "$homesize" ] || exit 1
    echo "UEFI setup will create GPT partitions on $uefi_disk."
    echo "Use only a dedicated blank disk. Existing data on that disk will be lost."
    printf 'Type %s to confirm: ' "$uefi_disk"
    read -r confirm && [ "$confirm" = "$uefi_disk" ] || exit 1
    uefi_disk_is_unmounted || exit 1
    result=$(gptsetup create "$uefi_disk" "$ROOTMB" "$gpt_home_mb" "$((TOTALMB - ROOTMB))" "$confirm") || exit 1
    [ "$(gptsetup inspect "$uefi_disk")" = "$result" ] || exit 1
    set -- $result
    [ "$#" -eq 5 ] && [ "$1 $2 $3 $4" = "$plan" ] || exit 1
    [ "${#5}" -eq 32 ] || exit 1
    uefi_gpt_minors "$uefi_disk" "$1" "$2" "$3" "$4" || exit 1
    echo "GPT partition table installed and verified on $uefi_disk."
)

# Inspect only the native four-role GPT profile, within the current
# installer filesystem capacity limit. Also check the exposed minors and
# existing EFI filesystem before allowing any destructive operation.
uefi_gpt_existing()
(
    disk=$1
    tmp=$2
    sectors=$(devsize "$disk") || exit 1
    case "$sectors" in ''|*[!0-9]*) exit 1 ;; esac
    [ "${#sectors}" -le 10 ] && [ "$sectors" -le 2147483647 ] || exit 1
    info=$(gptsetup inspect "$disk") || exit 1
    set -- $info
    [ "$#" -eq 5 ] && [ "$1" = "$uefi_esp_sectors" ] || exit 1
    [ "$2" -ge "$ROOTSECTS" ] && [ "$3" -ge 32768 ] &&
        [ "$4" -ge "$(( ( (USRKB + 1023) / 1024 + 3) * 2048 ))" ] || exit 1
    uefi_gpt_minors "$disk" "$1" "$2" "$3" "$4" || exit 1
    dd if="${disk}p0" of="$tmp/gpt-fat" bs=512 count=1 2>/dev/null || exit 1
    [ "$(stat -f %z "$tmp/gpt-fat")" = 512 ] || exit 1
    [ "$(dd if="$tmp/gpt-fat" bs=1 skip=82 count=8 2>/dev/null)" = 'FAT32   ' ] || exit 1
    bytes=$(od -An -v -tx1 -j 510 -N 2 "$tmp/gpt-fat") || exit 1
    set -- $bytes
    [ "$#" = 2 ] && [ "$1" = 55 ] && [ "$2" = aa ] || exit 1
    printf '%s\n' "$info"
)

# Preserve and compare whole metadata regions, not just sizes and the
# ESP GUID. These regions contain all four unique GUIDs and both GPTs.
# The native profile reserves a MiB at each end outside all partitions.
uefi_gpt_snapshot()
(
    disk=$1
    tmp=$2
    sectors=$(devsize "$disk") || exit 1
    [ "$sectors" -ge 4096 ] && [ "$sectors" -le 2147483647 ] || exit 1
    dd if="$disk" of="$tmp/gpt-first" bs=512 count=2048 2>/dev/null || exit 1
    dd if="$disk" of="$tmp/gpt-last" bs=512 skip="$((sectors - 2048))" count=2048 2>/dev/null || exit 1
    [ "$(stat -f %z "$tmp/gpt-first")" = 1048576 ] &&
        [ "$(stat -f %z "$tmp/gpt-last")" = 1048576 ] || exit 1
    printf '%s\n' "$sectors" > "$tmp/gpt-sectors"
)

uefi_gpt_unchanged()
(
    disk=$1
    tmp=$2
    sectors=$(devsize "$disk") || exit 1
    [ "$sectors" = "$(cat "$tmp/gpt-sectors")" ] || exit 1
    uefi_compare_region "$disk" "$tmp/gpt-first" 512 2048 &&
        uefi_compare_region "$disk" "$tmp/gpt-last" 512 2048 "$((sectors - 2048))"
)

uefi_gpt_reinstall_ready()
(
    uefi_disk_is_unmounted || exit 1
    [ "$(uefi_gpt_existing "$uefi_disk" "$uefi_backup_dir")" = "$uefi_gpt_original" ] &&
        uefi_gpt_unchanged "$uefi_disk" "$uefi_backup_dir"
)

# Accept exactly the native layout created by setup -E: active MINIX
# primary starting at sector 2048, adjacent 64 MiB ESP, two unused entries.
# Validate actual device sizes as well as the raw MBR before any writes.
uefi_existing_layout()
(
    disk=$1
    tmp=$2
    dd if="$disk" of="$tmp/mbr" bs=512 count=1 2>/dev/null || exit 1
    [ "$(stat -f %z "$tmp/mbr")" = 512 ] || exit 1
    # NetBSD od zero-pads decimal bytes (e.g. 085). Hex byte strings
    # avoid both decimal string mismatches and implicit shell octal.
    bytes=$(od -An -v -tx1 -j 440 -N 4 "$tmp/mbr") || exit 1
    set -- $bytes
    [ "$#" = 4 ] && [ "$((0x$1 + 0x$2 + 0x$3 + 0x$4))" -ne 0 ] || exit 1
    bytes=$(od -An -v -tx1 -j 446 -N 32 "$tmp/mbr") || exit 1
    set -- $bytes
    [ "$#" = 32 ] || exit 1
    [ "$1" = 80 ] && [ "$5" = 81 ] &&
        [ "${17}" = 00 ] && [ "${21}" = ef ] || exit 1
    first=$((0x${9} + (0x${10} << 8) + (0x${11} << 16) + (0x${12} << 24)))
    length=$((0x${13} + (0x${14} << 8) + (0x${15} << 16) + (0x${16} << 24)))
    start=$((0x${25} + (0x${26} << 8) + (0x${27} << 16) + (0x${28} << 24)))
    esp_length=$((0x${29} + (0x${30} << 8) + (0x${31} << 16) + (0x${32} << 24)))
    [ "$first" = 2048 ] && [ "$length" -gt 0 ] &&
        [ "$start" = "$((first + length))" ] &&
        [ "$esp_length" = "$uefi_esp_sectors" ] || exit 1
    bytes=$(od -An -v -tx1 -j 478 -N 34 "$tmp/mbr") || exit 1
    set -- $bytes
    [ "$#" = 34 ] || exit 1
    while [ "$#" -gt 2 ]; do [ "$1" = 00 ] || exit 1; shift; done
    [ "$1" = 55 ] && [ "$2" = aa ] || exit 1
    sectors=$(devsize "$disk") || exit 1
    [ "$sectors" -le 2147483647 ] &&
        [ "$((start + esp_length))" -le "$sectors" ] &&
        [ "$(devsize "${disk}p0")" = "$length" ] &&
        [ "$(devsize "${disk}p1")" = "$esp_length" ] || exit 1
    dd if="${disk}p1" of="$tmp/fat" bs=512 count=1 2>/dev/null || exit 1
    [ "$(stat -f %z "$tmp/fat")" = 512 ] || exit 1
    [ "$(dd if="$tmp/fat" bs=1 skip=82 count=8 2>/dev/null)" = 'FAT32   ' ] || exit 1
    bytes=$(od -An -v -tx1 -j 510 -N 2 "$tmp/fat") || exit 1
    set -- $bytes
    [ "$#" = 2 ] && [ "$1" = 55 ] && [ "$2" = aa ]
)

# Like GPT, retain the exact primary partition metadata from before
# confirmation. A structurally valid but different MBR is not the same disk.
uefi_mbr_reinstall_ready()
(
    uefi_disk_is_unmounted || exit 1
    uefi_existing_layout "$uefi_disk" "$uefi_backup_dir" || exit 1
    cmp -s "$uefi_backup_dir/mbr" "$uefi_backup_dir/mbr-original" || {
        echo "UEFI setup refuses changed MBR metadata; do not boot the target." >&2
        exit 1
    }
)

uefi_readback()
{
    uefi_compare_region "$1" "$2" 65536 "$uefi_esp_blocks"
}

# A failed update must never report success, even if the old ESP is
# successfully restored. This is I/O-error recovery, not atomic power-loss
# protection or a rollback of the reformatted root and /usr.
uefi_write_payload()
{
    target=$1
    payload=$2
    backup=$3
    # Do not begin an update with a truncated/oversized payload or with a
    # backup that no longer matches the original target bytes.
    if [ ! -f "$payload" ] ||
        [ "$(stat -f %z "$payload")" != "$((65536 * uefi_esp_blocks))" ]; then
        echo "EFI payload size is invalid; refusing to write." >&2
        return 1
    fi
    if [ -n "$backup" ] && ! uefi_readback "$target" "$backup"; then
        echo "EFI backup no longer matches the target; refusing to write." >&2
        return 1
    fi
    if dd if="$payload" of="$target" bs=65536 count="$uefi_esp_blocks" &&
        sync && uefi_readback "$target" "$payload"; then
        return 0
    fi
    echo "EFI partition update failed; do not boot the target." >&2
    if [ -n "$backup" ]; then
        if dd if="$backup" of="$target" bs=65536 count="$uefi_esp_blocks" &&
            sync && uefi_readback "$target" "$backup"; then
            echo "Original EFI partition restored; root and /usr may differ." >&2
        else
            echo "EFI rollback failed. Recover using the preserved ESP image from /usr/adm." >&2
        fi
    fi
    return 1
}

# /mnt is the final install mountpoint, never a disposable probe directory.
# Check it before writing any UEFI target partition metadata.
setup_mountpoint()
{
    mountpoint=$1
    if [ -L "$mountpoint" ] ||
       { [ ! -d "$mountpoint" ] && ! mkdir "$mountpoint"; }; then
        echo "Setup cannot use $mountpoint as its mountpoint." >&2
        return 1
    fi
    mounts=$(mount) || {
        echo "Setup could not verify the mount table." >&2
        return 1
    }
    busy=$(printf '%s\n' "$mounts" | awk -v dir="$mountpoint" '
        $2 == "on" && ($3 == dir || index($3, dir "/") == 1) { print $3 }') ||
        return 1
    if [ -n "$busy" ]; then
        echo "Setup refuses an existing mount on or below $mountpoint." >&2
        return 1
    fi
}

# Inspect the live mount table before claiming ownership or unmounting.
# Require a root entry, exact source and mountpoint, and no unknown children.
setup_mount_state()
(
    device=$1 point=$2 table=${3:-/proc/mounts}
    awk -v device="$device" -v point="$point" '
        $2 == "on" && $4 == "type" {
            if ($3 == "/") root = 1
            if ($1 == device && $3 == point) exact++
            else if ($1 == device || $3 == point || index($3, point "/") == 1)
                conflict = 1
        }
        END {
            if (!root || exact > 1 || conflict) exit 1
            print (exact == 1 ? "owned" : "absent")
        }' "$table" || {
            echo "Setup cannot verify $device at $point in $table." >&2
            exit 1
        }
)

# A just-exited chroot helper or outstanding FS work may temporarily keep a
# vnode busy. Verify ownership before each retry; never force an unmount.
setup_unmount_target()
(
    target=$1 point=${2:-}
    attempt=1
    while :; do
        if [ -n "$point" ]; then
            state=$(setup_mount_state "$target" "$point") || {
                echo "Setup cannot verify exclusive mount $target on $point; leaving it alone." >&2
                return 1
            }
            case "$state" in
                owned) ;;
                absent) return 0 ;;
                *) return 1 ;;
            esac
        fi
        if output=$(LC_ALL=C umount "$target" 2>&1); then
            if [ -n "$point" ]; then
                state=$(setup_mount_state "$target" "$point") || return 1
                [ "$state" = absent ] || {
                    echo "Setup could not verify unmount of $target from $point." >&2
                    return 1
                }
            fi
            return 0
        fi
        printf '%s: %s\n' "$target" "$output" >&2
        case "$output" in
            *"Device busy"*) ;;
            *) return 1 ;;
        esac
        [ "$attempt" -lt 5 ] || {
            echo "Setup cannot safely unmount $target; do not boot this target." >&2
            mount >&2
            return 1
        }
        sync
        sleep 1 || return 1
        attempt=$((attempt + 1))
    done
)

setup_owned_root=
setup_owned_usr=
setup_owned_home=

# Record ownership only after a successful mount at an initially free point.
setup_mount_owned()
{
    setup_role=$1 setup_device=$2 setup_access=${3:-rw}
    case "$setup_role" in
        root) setup_point=/mnt; [ -z "$setup_owned_root" ] || return 1 ;;
        usr) setup_point=/mnt/usr; [ -z "$setup_owned_usr" ] || return 1 ;;
        home) setup_point=/mnt/home; [ -z "$setup_owned_home" ] || return 1 ;;
        *) return 1 ;;
    esac
    setup_state=$(setup_mount_state "$setup_device" "$setup_point") || return 1
    [ "$setup_state" = absent ] || {
        echo "Setup refuses an existing or unverifiable mount at $setup_point." >&2
        return 1
    }
    case "$setup_access" in
        ro) mount -r "$setup_device" "$setup_point" >/dev/null || return 1 ;;
        rw) mount "$setup_device" "$setup_point" >/dev/null || return 1 ;;
        *) return 1 ;;
    esac
    case "$setup_role" in
        root) setup_owned_root=$setup_device ;;
        usr) setup_owned_usr=$setup_device ;;
        home) setup_owned_home=$setup_device ;;
    esac
    setup_state=$(setup_mount_state "$setup_device" "$setup_point") || return 1
    [ "$setup_state" = owned ] || {
        echo "Setup could not verify mount of $setup_device on $setup_point." >&2
        return 1
    }
}

setup_unmount_owned()
{
    case "$1" in
        root) setup_device=$setup_owned_root; setup_point=/mnt ;;
        usr) setup_device=$setup_owned_usr; setup_point=/mnt/usr ;;
        home) setup_device=$setup_owned_home; setup_point=/mnt/home ;;
        *) return 1 ;;
    esac
    [ -n "$setup_device" ] || return 0
    setup_unmount_target "$setup_device" "$setup_point" || return 1
    case "$1" in
        root) setup_owned_root= ;;
        usr) setup_owned_usr= ;;
        home) setup_owned_home= ;;
    esac
}

# Single EXIT handler for fresh installs and reinstalls, including errors
# after partial mounting, configuration and signals. Never unmount others.
setup_exit_cleanup()
{
    setup_rc=$1
    trap - EXIT
    trap '' HUP INT TERM
    if [ -n "$setup_owned_root$setup_owned_usr$setup_owned_home" ]; then
        [ "$setup_rc" -ne 0 ] || setup_rc=1
        echo "Installation incomplete; cleaning up owned mounts. Do not boot this target." >&2
        if cd /; then
            sync
            setup_unmount_owned home || setup_rc=1
            setup_unmount_owned usr || setup_rc=1
            if [ -z "$setup_owned_home$setup_owned_usr" ]; then
                setup_unmount_owned root || setup_rc=1
            else
                echo "Setup leaves the root mounted because a child could not be unmounted." >&2
                setup_rc=1
            fi
        else
            setup_rc=1
        fi
    fi
    if [ -n "${uefi_backup_dir:-}" ]; then
        rm -rf "$uefi_backup_dir" || setup_rc=1
    fi
    exit "$setup_rc"
}

# A blank disk in UEFI mode has no previous /home to preserve. The legacy
# reinstall probe uses a separate temporary directory, even on a RAM root.
probe_existing_home()
(
    [ -z "$1" ] || exit 1
    probe=$(mktemp -d /tmp/setup-home.XXXXXX) || exit 2
    probe_device=/dev/$2
    probe_owned=no
    trap 'probe_rc=$?; trap - EXIT; trap "" HUP INT TERM;
        if [ "$probe_owned" = yes ]; then
            if ! setup_unmount_target "$probe_device" "$probe"; then exit 2; fi
        fi
        rmdir "$probe" || exit 2; exit "$probe_rc"' EXIT
    trap 'exit 2' HUP INT TERM
    probe_state=$(setup_mount_state "$probe_device" "$probe") || exit 2
    [ "$probe_state" = absent ] || exit 2
    if ! mount -r "$probe_device" "$probe" >/dev/null 2>&1; then
        exit 1
    fi
    probe_owned=yes
    exit 0
)

if [ "$USER" != root ]
then	echo "Please run setup as root."
	exit 1
fi

if [ -n "$uefi_disk" ]; then
    [ "$#" -eq 0 ] || usage
    if [ ! -b "$uefi_disk" ] || [ ! -f "$uefi_payload" ] ||
       [ "$(stat -f %z "$uefi_payload")" != "$((uefi_esp_sectors * 512))" ]; then
        echo "UEFI setup requires native installation media and a supported disk." >&2
        exit 1
    fi
fi

# Reject unsafe explicit targets before reading every archive from a slow CD.
# This is only an early read-only check. The original size, mount and blank
# checks still run at partitioning time and again after confirmation.
uefi_preflight_target()
(
    [ -n "$uefi_disk" ] || exit 0
    uefi_disk_is_unmounted || exit 1
    [ "$uefi_mode" = E ] || exit 0
    uefi_disk_sectors=$(devsize "$uefi_disk") || exit 1
    case "$uefi_disk_sectors" in ''|*[!0-9]*) exit 1 ;; esac
    [ "${#uefi_disk_sectors}" -le 10 ] &&
        [ "$uefi_disk_sectors" -ge 4096 ] &&
        [ "$uefi_disk_sectors" -le 2147483647 ] || exit 1
    uefi_tmp=$(mktemp -d /tmp/setup-uefi-check.XXXXXX) || exit 1
    trap 'rm -rf "$uefi_tmp"' EXIT
    trap 'exit 1' HUP INT TERM
    uefi_zero=$uefi_tmp/zero
    dd if=/dev/zero of="$uefi_zero" bs=65536 count=1 2>/dev/null || exit 1
    uefi_disk_is_empty
)

# Release makesums uses NetBSD cksum -a sha512, producing one
# "SHA512 (name.tgz) = digest" record per set. Validate the complete
# manifest before invoking cksum: no missing, duplicate or unrelated paths,
# and never feed an unchecked manifest to cksum -c (which accepts other
# algorithms and opens the paths contained in the input).
check_set_checksums()
(
    cd "$1" || exit 1
    [ -f SHA512 ] && [ -r SHA512 ] && [ -s SHA512 ] || {
        echo "Missing or empty installation SHA512 manifest." >&2
        exit 1
    }
    records=$(LC_ALL=C awk '
        BEGIN {
            for (i = 2; i < ARGC; i++) {
                name = substr(ARGV[i], 3)
                if (name !~ /^[A-Za-z0-9][A-Za-z0-9._+-]*\.tgz$/)
                    invalid = 1
                files[name] = 1
                delete ARGV[i]
            }
        }
        {
            if (NF != 4 || $1 != "SHA512" || $3 != "=" ||
                $2 !~ /^\([A-Za-z0-9][A-Za-z0-9._+-]*\.tgz\)$/ ||
                length($4) != 128 || $4 !~ /^[0-9a-f]+$/) {
                invalid = 1
                next
            }
            name = substr($2, 2, length($2) - 2)
            if ($0 != "SHA512 (" name ") = " $4 ||
                !(name in files) || ++seen[name] != 1) {
                invalid = 1
                next
            }
            print name, $4
        }
        END {
            for (name in files)
                if (seen[name] != 1)
                    invalid = 1
            if (invalid)
                exit 1
        }' SHA512 ./*.tgz) || {
        echo "Invalid or incomplete installation SHA512 manifest." >&2
        exit 1
    }
    # Keep only the small manifest in memory; cksum streams the archive.
    # Check its exit status separately, even if it printed a full digest.
    while IFS=' ' read -r name expected; do
        echo "Setup verification: SHA512 $name" >&2
        digest=$(LC_ALL=C cksum -a sha512 -q "./$name") &&
            [ "$digest" = "$expected" ] || {
            echo "Installation set SHA512 verification failed: $name" >&2
            exit 1
        }
    done <<EOF
$records
EOF
)

# The installed HDD also ships /bin/setup, but has no distribution sets.
# Check before autopart or the first write to a dedicated EFI disk.
check_sets()
(
    dir=$1
    status_dir=$(mktemp -d /tmp/setup-sets.XXXXXX) || exit 1
    pax_status=$status_dir/pax
    gzip_status=$status_dir/gzip
    trap 'rm -rf "$status_dir"' EXIT
    trap 'exit 1' HUP INT TERM
    for file in "$dir"/minix-base.tgz "$dir"/minix-kernel.tgz \
        "$dir"/*.tgz "$dir"/*.count "$dir"/*.size; do
        [ -f "$file" ] && [ -r "$file" ] && [ -s "$file" ] || {
            echo "Missing or empty installation file: $file" >&2
            exit 1
        }
        case "$file" in
            *.tgz) continue ;;
        esac
        [ -s "${file%.*}.tgz" ] || exit 1
    done
    check_set_checksums "$dir" || exit 1
    for archive in "$dir"/*.tgz; do
        for meta in "${archive%.tgz}.count" "${archive%.tgz}.size"; do
            awk 'NF != 1 || $1 !~ /^[0-9]+$/ || $1 < 1 {exit 1}
                 END {if (NR != 1) exit 1}' "$meta" || {
                echo "Invalid installation metadata: $meta" >&2
                exit 1
            }
        done
        echo "Setup verification: archive ${archive##*/}" >&2
        # Validate gzip CRC/length and the pax archive in one optical read.
        # Pax can stop at the tar end marker before gzip reaches its trailer.
        # Drain the remaining decompressed stream even when pax exits early.
        # Capture both exit statuses independently: POSIX sh reports only
        # the last pipeline status. Never store a full listing in RAM.
        : >"$pax_status" && : >"$gzip_status" || exit 1
        if ! (gzip -dc "$archive" &&
            printf '%s\n' ok >"$gzip_status") |
            (pax_ok=no
             pax -O -E 0 && pax_ok=yes
             cat >/dev/null && [ "$pax_ok" = yes ] &&
                printf '%s\n' ok >"$pax_status") |
            awk 'END {exit (NR == 0)}' ||
            [ "$(cat "$gzip_status")" != ok ] ||
            [ "$(cat "$pax_status")" != ok ]; then
            echo "Invalid installation archive: $archive" >&2
            exit 1
        fi
    done
    awk '{bytes += $1} END {printf "%.0f\n", int((bytes+1023)/1024)}' "$dir"/*.size
)

# Copy mountpoint attributes only after successfully reading them. Ownership
# changes precede chmod so that they cannot silently strip special mode bits.
setup_copy_attrs()
(
    source=$1 destination=$2
    mode=$(stat -f %Lp "$source") || exit 1
    uid=$(stat -f %u "$source") || exit 1
    gid=$(stat -f %g "$source") || exit 1
    case "$mode" in ''|*[!0-7]*) exit 1 ;; esac
    case "$uid" in ''|*[!0-9]*) exit 1 ;; esac
    case "$gid" in ''|*[!0-9]*) exit 1 ;; esac
    chown "$uid" "$destination" && chgrp "$gid" "$destination" && chmod "$mode" "$destination"
)

# Never publish a partial or world-readable seed file. Keep the temporary
# file beside the final path, then rename only after a complete random read.
setup_save_random()
(
    seed=$1
    umask 077
    [ ! -d "$seed" ] || exit 1
    mkdir -p "${seed%/*}" || exit 1
    seed_tmp=$(mktemp "${seed%/*}/.random.dat.XXXXXX") || exit 1
    trap 'rm -f "$seed_tmp"' EXIT
    trap 'exit 1' HUP INT TERM
    dd if=/dev/random of="$seed_tmp" bs=1024 count=1 || exit 1
    [ "$(stat -f %z "$seed_tmp")" = 1024 ] || exit 1
    chmod 600 "$seed_tmp" || exit 1
    mv -f "$seed_tmp" "$seed" || exit 1
    [ -f "$seed" ] && [ ! -L "$seed" ] &&
        [ "$(stat -f %z "$seed")" = 1024 ]
)

extract_sets()
(
    dir=$1
    cd "$2" || exit 1
    for archive in "$dir"/*.tgz; do
        echo "Extracting ${archive##*/}..."
        # A progressbar pipeline used to hide the exit status of pax.
        [ -s "$archive" ] && pax -Orz -f "$archive" -pe || {
            echo "Extraction failed: $archive" >&2
            exit 1
        }
    done
    [ -d dev ] && [ -d etc ] && [ -x bin/sh ] && [ -s boot/minix/.temp/kernel ]
)

sets=/$setup_arch/binary/sets
uefi_preflight_target || exit 1
echo "Checking installation archives in $sets..."
USRKB=$(check_sets "$sets") || {
    echo "Setup aborted before disk selection. Boot the installation USB or CD." >&2
    exit 1
}
TOTALMB=$((3 + (USRKB + 1023) / 1024 + ROOTMB))

# /etc/mtab is a compatibility symlink to /proc/mounts. Read the
# live table directly, and stop before disk selection if startup did not
# make it available. UEFI checks it again immediately before disk changes.
setup_mount_table "" /proc/mounts >/dev/null || exit 1
trap 'setup_exit_cleanup "$?"' EXIT
trap 'exit 1' HUP INT TERM

echo -n "
Welcome to the MINIX 3 setup script.  This script will guide you in setting up
MINIX on your machine.  Please consult the manual for detailed instructions.

Note 1: If the screen blanks, hit CTRL+F3 to select \"software scrolling\".
Note 2: If things go wrong then hit CTRL+C to abort and start over.
Note 3: Default answers, like [y], can simply be chosen by hitting ENTER.
Note 4: If you see a colon (:) then you should hit ENTER to continue.
:"
read ret

# begin Step 1
echo ""
echo " --- Step 1: Select keyboard type --------------------------------------"
echo ""

    echo "What type of keyboard do you have?  You can choose one of:"
    echo ""
    ls -C /usr/lib/keymaps | sed -e 's/\.map//g' -e 's/^/    /'
    echo ""
step1=""
while [ "$step1" != ok ]
do
    echo -n "Keyboard type? [us-std] "; read keymap
    test -n "$keymap" || keymap=us-std
    if [ -n "$uefi_disk" ] || [ "$(sysenv serial_only)" = 1 ]; then
        # The native UEFI profile uses serial, not the keyboard driver.
        case "$keymap" in
          *[!A-Za-z0-9_-]*) warn "invalid keyboard"; continue ;;
        esac
        if [ -f "/usr/lib/keymaps/$keymap.map" ]; then step1=ok
        else warn "invalid keyboard"; fi
    elif loadkeys "/usr/lib/keymaps/$keymap.map" 2>/dev/null
    then step1=ok 
    else warn "invalid keyboard"
    fi
done
# end Step 1

# begin Step 2
#step2=""
#while [ "$step2" != ok ]
#do
#	echo ""
#	echo " --- Step 2: Select minimal or full distribution -----------------------"
#	echo ""
#	echo "You can install MINIX as (M)inimal or (F)ull. (M)inimal"
#	echo "includes only the binary system and basic system sources."
#	echo "(F)ull also includes commands sources."
#	echo ""
#	echo "Please select:"
#	echo "  (M)inimal install (only basic sources) ($NOSRCMB MB required)"
#	echo "  (F)ull install (full install) ($TOTALMB MB required)"
#	echo " "
#	echo -n "Basic (M)inimal or (F)ull install? [F] "
#	read conf
#	case "$conf" in
#	"") 	step2="ok"; nobigsource="" ;;
#	[Ff]*)	step2="ok"; nobigsource="" ;;
#	[Mm]*)	step2="ok"; nobigsource="1"; TOTALMB=$NOSRCMB; USRFILES=$NOSRCUSRFILES ;;
#	esac
#done
# end Step 2

echo ""
echo " --- Step 2: Selecting full distribution -------------------------------"
echo ""
nobigsource=""

# begin Step 3
if [ -n "$uefi_disk" ]; then
    setup_mountpoint /mnt || exit 1
    if [ "$uefi_mode" = E ]; then
        uefi_partition_target || exit 1
    elif [ "$uefi_mode" = G ]; then
        uefi_disk_is_unmounted || exit 1
        devsize=$(uefi_gpt_initial) || exit 1
        echo "Selected dedicated GPT disk $uefi_disk (no changes yet)."
    else
        uefi_disk_is_unmounted || exit 1
        uefi_backup_dir=$(mktemp -d /tmp/setup-efi-backup.XXXXXX) || exit 1
        if uefi_gpt_original=$(uefi_gpt_existing "$uefi_disk" "$uefi_backup_dir"); then
            uefi_gpt=yes
            # Snapshot all GPT metadata before confirmation; never recreate it.
            uefi_gpt_snapshot "$uefi_disk" "$uefi_backup_dir" || exit 1
            uefi_gpt_reinstall_ready || exit 1
            set -- $uefi_gpt_original
            devsize=$(($2 + $3 + $4))
            esp=${uefi_disk}p0
        else
            uefi_existing_layout "$uefi_disk" "$uefi_backup_dir" || {
                echo "UEFI upgrade refuses an unknown or inconsistent disk layout." >&2
                exit 1
            }
            cp "$uefi_backup_dir/mbr" "$uefi_backup_dir/mbr-original" || exit 1
            esp=${uefi_disk}p1
        fi
        echo "UEFI setup will reinstall MINIX and update the EFI partition on $uefi_disk."
        printf 'Type %s to confirm: ' "$uefi_disk"
        read -r confirm && [ "$confirm" = "$uefi_disk" ] || exit 1
        if [ "$uefi_gpt" = yes ]; then
            uefi_gpt_reinstall_ready || exit 1
        else
            uefi_mbr_reinstall_ready || exit 1
        fi
        uefi_backup=$uefi_backup_dir/esp.img
        # A RAM installer must have enough space for the backup before
        # the root partition is formatted. Failure is non-destructive.
        dd if="$esp" of="$uefi_backup" bs=65536 count="$uefi_esp_blocks" || exit 1
        [ "$(stat -f %z "$uefi_backup")" = "$((uefi_esp_sectors * 512))" ] || exit 1
        uefi_readback "$esp" "$uefi_backup" || exit 1
    fi
    if [ "$uefi_gpt" = yes ]; then
        primary=${uefi_disk#/dev/}
    else
        primary=${uefi_disk#/dev/}p0
        devsize=$(devsize "/dev/$primary") || exit 1
    fi
else
step3=""
while [ "$step3" != ok ]
do
	echo ""
	echo " --- Step 3: Create or select a partition for MINIX 3 -------------------"
	echo ""

    echo "Now you need to create a MINIX 3 partition on your hard disk."
    echo "You can also select one that's already there."
    echo " "
    echo "If you have an existing installation, reinstalling will let you"
    echo "keep your current partitioning and subpartitioning, and overwrite"
    echo "everything except your s1 subpartition (/home). If you want to"
    echo "reinstall, select your existing minix partition."
    echo " "
    echo "Unless you are an expert, you are advised to use the automated"
    echo "step-by-step help in setting up."
    echo ""
    ok=""
    while [ "$ok" = "" ]
    do
	    echo -n "Press ENTER for automatic mode, or type 'expert': "
	    read -r mode || exit 1
	    if [ -z "$mode" ]; then auto="1"; ok="yes"; fi 
	    if [ "$mode" = expert ]; then auto=""; ok="yes"; fi
	    if [ "$ok" != yes ]; then warn "try again"; fi 
    done

	primary=

	if [ -z "$auto" ]
	then
		# Expert mode
		echo -n "
MINIX needs one primary partition of $TOTALMB MB for a full install,
plus what you want for /home.

If there is no free space on your disk then you have to choose an option:
   (1) Delete one or more partitions
   (2) Allocate an existing partition to MINIX 3
   (3) Exit setup and shrink a partition using a different OS

To make this partition you will be put in the editor \"part\".  Follow the
advice under the '!' key to make a new partition of type MINIX.  Do not
touch an existing partition unless you know precisely what you are doing!
Please note the name of the partition (e.g. c0d0p1, c0d1p3, c1d1p0) you
make.  (See the devices section in usage(8) on MINIX device names.)
:"
		read -r ret || exit 1

		while [ -z "$primary" ]
		do
		    part || exit

		    echo -n "
Please finish the name of the primary partition you have created:
(Just type ENTER if you want to rerun \"part\")                   /dev/"
		    read -r primary || exit 1
		done
		echo ""
		echo "This is the point of no return.  You have selected to install MINIX"
		echo "on partition /dev/$primary.  Please confirm that you want to use this"
		echo "selection to install MINIX."
		echo ""
		confirmation=""

		if [ ! -b "/dev/$primary" ]
		then	echo "/dev/$primary is not a block device."
		fi

		while [ -z "$confirmation" -o "$confirmation" != yes -a "$confirmation" != no ]
		do
			echo -n "Are you sure you want to continue? Please enter 'yes' or 'no': "
			read -r confirmation || exit 1
			if [ "$confirmation" = yes ]; then step3=ok; fi
		done
		biosdrivename="Actual BIOS device name unknown, due to expert mode."
	else
		if [ "$auto" = "1" ]
		then
			# Automatic mode
			PF="/tmp/pf"
			if autopart -m$TOTALMB -f$PF
			then	if [ -s "$PF" ]
				then
					set `cat $PF`
					bd="$1"
					bdn="$2"
					biosdrivename="Probably, the right command is \"boot $bdn\"."
					if [ -b "/dev/$bd" ]
					then	primary="$bd"
					else	echo "Funny device $bd from autopart."
					fi
				else
					echo "Didn't find output from autopart."
				fi 
			else	echo "Autopart refused or failed; no automatic retry."
				exit 1
			fi

			# Reset at retries and timeouts in case autopart left
			# them messy.
			atnormalize

			if [ -n "$primary" ]; then step3=ok; fi
		fi
	fi

	if [ ! -b "/dev/$primary" ]
	then	echo Doing step 3 again.
		step3=""
	else
		devsize="`devsize /dev/$primary`"

		if [ "$devsize" -lt 1 ]
		then	echo "/dev/$primary is a 0-sized device."
			step3=""
		fi
	fi
done	# while step3 != ok
fi
# end Step 3

# Check the actual whole disk again, even if an expert manually entered a
# primary minor. This is independent of the installation medium/ESP payload
# and catches detectable damaged GPTs as well as native EFI MBR layouts.
if [ -z "$uefi_disk" ]; then
    case "$primary" in
      c[0-9]d[0-9]p[0-3])
        autopart -C "/dev/${primary%p?}" || exit 1 ;;
      *)
        echo "Unsupported primary partition name: /dev/$primary" >&2
        exit 1 ;;
    esac
fi

if [ "$uefi_gpt" = yes ]; then
    root=${primary}p1
    home=${primary}p2
    usr=${primary}p3
else
    root=${primary}s0
    home=${primary}s1
    usr=${primary}s2
fi
if [ -z "$uefi_disk" ]; then
    mounted=$(setup_mount_table "/dev/${primary%p?}" /proc/mounts) || exit 1
    if [ -n "$mounted" ]; then
        echo "Setup refuses a mounted target disk; unmount it before restarting setup." >&2
        exit 1
    fi
fi

devsizemb="`expr $devsize / 1024 / 2`"
maxhome="`expr $devsizemb - $TOTALMB - 1`"

if [ "$devsizemb" -lt "$TOTALMB" ]
then	echo "The selected partition ($devsizemb MB) is too small."
	echo "You'll need $TOTALMB MB at least."
	exit 1
fi

if [ "$maxhome" -lt 1 ]
then	echo "Note: you can't have /home with that size partition."
	maxhome=0
fi

[ -n "$uefi_disk" ] || setup_mountpoint /mnt || exit 1

confirm=""

while [ "$confirm" = "" ]
do
	auto=""
	echo ""
echo " --- Step 4: Reinstall choice ------------------------------------------"
	if probe_existing_home "$( case "$uefi_mode" in E|G) echo fresh ;; esac )" "$home"
	then
		echo ""
		echo "You have selected an existing MINIX 3 partition."
		echo "Type F for full installation (to overwrite entire partition)"
		echo "Type R for a reinstallation (existing /home will not be affected)"
		echo ""
		echo -n "(F)ull or (R)einstall? [R] "
		read conf || exit 1
		case "$conf" in
		"") 	confirm="ok"; auto="r"; ;;
		[Rr]*)	confirm="ok"; auto="r"; ;;
		[Ff]*)	confirm="ok"; auto="" ;;
		esac

	else	[ "$?" -eq 1 ] || exit 1
		echo ""
        # A failed mount is not evidence that an existing s1 is empty.
        if [ "$uefi_mode" != E ] && [ "$uefi_mode" != G ] && [ "$(devsize "/dev/$home" 2>/dev/null)" != 0 ]; then
            echo "Cannot verify existing /home. Full installation will erase this partition."
            printf 'Type F to erase it or press ENTER to cancel: '
            read -r answer && [ "$answer" = F ] || exit 1
        fi
		echo "No old /home found. Doing full install."
		echo ""
		confirm="ok";
	fi

done

follow_root=no
nohome="0"

homesize=""
if [ "$uefi_gpt" = yes ] && [ "$uefi_mode" = U ]; then
    # Both F and R keep the existing GPT geometry. Only R preserves /home.
    # Require the managed GPT fstab policy before a preserve-home reinstall.
    set -- $uefi_gpt_original
    gpt_home_sectors=$3
    homemb="$((gpt_home_sectors / 2048)) MB (unchanged)"
    if [ "$auto" = r ]; then
        setup_mount_owned root "/dev/$root" ro || exit 1
        if ! grep -qx '# MINIX EFI GPT follow root disk' /mnt/etc/fstab; then
            echo "Cannot verify the GPT installation policy. Reinstallation cancelled." >&2
            exit 1
        fi
        setup_unmount_owned root || exit 1
        homesize=exist
    else
        homesize=$gpt_home_sectors
    fi
    echo "Keeping the existing GPT partition table; /home size: $homemb."
elif [ ! "$auto" = r ]
then	
echo ""
echo " --- Step 5: Select the size of /home ----------------------------------"
	while [ -z "$homesize" ]
	do

		# 20% of what is left over after / and /usr
		# are taken.
		defmb="`expr $maxhome / 5`"
		if [ "$uefi_gpt" = yes ] && [ "$defmb" -lt 16 ]; then defmb=16; fi
		if [ "$defmb" -gt "$maxhome" ]
		then
			defmb=$maxhome
		fi

		echo ""
		echo "MINIX will take up $TOTALMB MB, without /home."
		echo -n "How big do you want your /home to be in MB (0-$maxhome) ? [$defmb] "
		read -r homesize || exit 1
		if [ "$homesize" = "" ] ; then homesize=$defmb; fi
        case "$homesize" in
            *[!0-9]*) warn "Enter a whole number of MiB."; homesize=""; continue ;;
        esac
        if [ "${#homesize}" -gt 9 ]; then homesize=""; continue; fi
        if [ "$uefi_gpt" = yes ] && [ "$homesize" -lt 16 ]; then
            warn "The GPT profile requires at least 16 MiB for /home."
            homesize=""
            continue
        fi
		if [ "$homesize" -lt 1 ]
		then	nohome=1
			echo "Ok, not making a /home."
			homesize=0
		else
			if [ "$homesize" -gt "$maxhome" ]
			then	echo "That won't fit!"
				homesize=""
			else
				echo ""
				echo -n "$homesize MB Ok? [Y] "
				read -r ok || exit 1
				[ "$ok" = Y -o "$ok" = y -o "$ok" = "" ] || homesize=""
			fi
		fi
		echo ""
	done
	# Homesize in sectors
    gpt_home_mb=$homesize
	homemb="$homesize MB"
	homesize="`expr $homesize '*' 1024 '*' 2`"
else
	# Root size same as our default? If not, warn and keep old root size
	ROOTSECTSDEFAULT=$ROOTSECTS
	ROOTSECTS="`devsize /dev/$root`"
	ROOTMB="`expr $ROOTSECTS / 2048`"
	if [ $ROOTSECTS -ne $ROOTSECTSDEFAULT ]
	then
		# Check if we 
		echo "Root partition size `expr $ROOTSECTS / 2`kb differs from default `expr $ROOTSECTSDEFAULT / 2`kb."
		echo "This is not a problem, but you may want to do a fresh install at some point to"
		echo "be able to benefit from the new default."
	fi

    # Keep all offsets (in particular s1) and the existing EFI boot policy.
    if ! [ "$(devsize /dev/$usr)" -ge "$((USRKB * 2))" ]; then
        echo "Existing /usr is too small for this distribution." >&2
        exit 1
    fi
    setup_mount_owned root "/dev/$root" ro || exit 1
    if grep -qx '# MINIX EFI follow root disk' /mnt/etc/fstab; then
        follow_root=yes
    elif [ "$?" -ne 1 ]; then
        echo "Cannot read existing fstab. Reinstallation cancelled." >&2
        exit 1
    fi
    setup_unmount_owned root || exit 1

	# Recompute totals based on root size
	TOTALMB="`expr 3 + $USRKB / 1024 + $ROOTMB`"
	maxhome="`expr $devsizemb - $TOTALMB - 1`"

	homepart="`devsize /dev/$home`"
	homesize="`expr $homepart / 2 / 1024`"
	if [ "$homesize" -gt "$maxhome" ]
	then
		echo "Sorry, but your /home is too big ($homesize MB) to leave enough"
		echo "space on the rest of the partition ($devsizemb MB) for your"
		echo "selected installation size ($TOTALMB MB)."
		exit 1
	fi
	# Homesize unchanged (reinstall)
	homesize=exist
	homemb="current size"
fi

minblocksize=1
maxblocksize=64
blockdefault=4

if [ ! "$auto" = "r" ]
then
	echo ""
echo " --- Step 6: Select a block size ---------------------------------------"
	echo ""
	
	echo "The default file system block size is $blockdefault kB."
	echo ""
	
	while [ -z "$blocksize" ]
	do	
		echo -n "Block size in kilobytes? [$blockdefault] "; read -r blocksize || exit 1
		test -z "$blocksize" && blocksize=$blockdefault
        case "$blocksize" in *[!0-9]*) blocksize=""; continue ;; esac
        if [ "${#blocksize}" -gt 2 ]; then blocksize=""; continue; fi
		if [ "$blocksize" -lt $minblocksize -o "$blocksize" -gt $maxblocksize ]
		then	
			warn "At least $minblocksize kB and at most $maxblocksize kB please."
			blocksize=""
		fi
	done
else
	blocksize=$blockdefault
fi

blocksizebytes="`expr $blocksize '*' 1024`"

bootsectors=$BOOTXXSECTS

# UEFI upgrade may have waited for user input since the initial media check.
# Recheck before partitioning or formatting an existing MINIX installation.
if [ "$uefi_mode" = U ]; then
    current_kb=$(check_sets "$sets") && [ "$current_kb" = "$USRKB" ] || {
        echo "Reinstall aborted before formatting. Check installation USB or CD and restart setup." >&2
        exit 1
    }
    if [ "$uefi_gpt" != yes ]; then
        uefi_mbr_reinstall_ready || exit 1
        uefi_readback "$esp" "$uefi_backup" || exit 1
    fi
fi

if [ -z "$uefi_disk" ]; then
    # Revalidate immediately before any legacy bootstrap/partition writes.
    autopart -C "/dev/${primary%p?}" || exit 1
    check_mbr
fi

if [ "$uefi_gpt" = yes ]; then
    echo "GPT partitions on $uefi_disk: p0 EFI, p1 /, p2 /home, p3 /usr."
    if [ "$uefi_mode" = G ]; then
        uefi_gpt_create || exit 1
    else
        uefi_gpt_reinstall_ready || exit 1
        uefi_readback "${uefi_disk}p0" "$uefi_backup" || exit 1
    fi
else
echo "
You have selected to (re)install MINIX 3 in the partition /dev/$primary.
Subpartitions on /dev/$primary:

    Root subpartition:	/dev/$root	$ROOTMB MB
    /home subpartition:	/dev/$home	$homemb
    /usr subpartition:	/dev/$usr	rest of $primary
"
					# Secondary master bootstrap.
# New boot doesn't require mbr on pN (bootxx will be there)
# When necessarily mbr is installed on dN by partition.
					# Partition the primary.
if [ "$auto" != r ]; then
    partition /dev/$primary $bootsectors 81:${ROOTSECTS}* 81:$homesize 81:0+ > /dev/null || exit 1
fi
fi

echo "Creating /dev/$root for / .."
mkfs.mfs /dev/$root || exit

if [ "$nohome" = 0 ]
then
	if [ ! "$auto" = r ]
	then	echo "Creating /dev/$home for /home .."
		mkfs.$FSTYPE -B $blocksizebytes /dev/$home || exit
	fi
else	echo "Skipping /home"
fi

echo "Creating /dev/$usr for /usr .."
mkfs.$FSTYPE -B $blocksizebytes /dev/$usr || exit

if [ "$nohome" = 0 ]
then
	fshome="/dev/$home	/home	$FSTYPE	rw			0	2"
else	fshome=""
fi

echo ""
echo " --- Step 7: Wait for files to be copied -------------------------------"
echo ""
echo "All files will now be copied to your hard disk. This may take a while."
echo ""

setup_mount_owned root "/dev/$root" || exit 1
mkdir -p /mnt/usr || exit 1
setup_mount_owned usr "/dev/$usr" || exit 1
# Keep a preserved home offline throughout extraction.
mkdir -p /mnt/home || exit 1
if [ "$nohome" = 0 ] && [ "$auto" != r ]; then
    setup_mount_owned home "/dev/$home" || exit 1
fi

extract_sets "$sets" /mnt && (cd /mnt/dev && MAKEDEV -s all) || {
    echo "Installation incomplete. Do not boot this target." >&2
    exit 1
}

# Required mountpoint permissions; do not report an incomplete install as OK.
setup_copy_attrs /usr /mnt/usr || {
    echo "Cannot set /usr ownership or permissions. Installation incomplete." >&2
    exit 1
}
if [ "$nohome" = 0 ]; then
    setup_copy_attrs /home /mnt/home || {
        echo "Cannot set /home ownership or permissions. Installation incomplete." >&2
        exit 1
    }
fi

# CD remnants that aren't for the installed system
rm /mnt/etc/issue /mnt/CD /mnt/.* 2>/dev/null
echo >/mnt/etc/fstab "/dev/$root	/		mfs	rw			0	1
/dev/$usr	/usr		$FSTYPE	rw			0	2
$fshome
none		/sys		devman	rw,rslabel=devman	0	0
none		/dev/pts	ptyfs	rw,rslabel=ptyfs	0	0" || exit 1
if [ "$uefi_gpt" = yes ]; then
    echo '# MINIX EFI GPT follow root disk' >> /mnt/etc/fstab || exit 1
elif [ -n "$uefi_disk" ] || [ "$follow_root" = yes ]; then
    echo '# MINIX EFI follow root disk' >> /mnt/etc/fstab || exit 1
fi

					# National keyboard map.
if [ -n "$keymap" ]; then
    cp -p "/usr/lib/keymaps/$keymap.map" /mnt/etc/keymap || {
        echo "Cannot save selected keyboard map. Installation incomplete." >&2
        exit 1
    }
fi

# XXX we have to use "-f" here, because installboot worries about BPB, which
# we don't have...
if [ -z "$uefi_disk" ] && [ "$follow_root" != yes ]; then
    installboot_nbsd -f /dev/$primary /usr/mdec/bootxx_minixfs3 >/dev/null || exit
fi
# give the install the boot loader
if [ "$setup_arch" = i386 ]; then
    cp /usr/mdec/boot_monitor /mnt/ || exit 1
fi
minixdir=/mnt/boot/minix_default
if [ ! -f $minixdir/kernel ]
then	rm -rf $minixdir
	cp -r /mnt/boot/minix/.temp $minixdir || exit 1
fi
if [ ! -e /mnt/boot/minix_latest ]
then	ln -sf minix_default /mnt/boot/minix_latest || exit 1
fi
chroot /mnt update_bootcfg || exit 1

bios="`echo $primary | sed -e 's/d./dX/g' -e 's/c.//g'`"

echo "Saving random data.."
setup_save_random /mnt/usr/adm/random.dat || {
    echo "Cannot save a complete random seed. Installation incomplete." >&2
    exit 1
}

# Networking.
echo ""
echo " --- Step 8: Select your Ethernet chip ---------------------------------"
echo ""

/bin/netconf -p /mnt || echo FAILED TO CONFIGURE NETWORK

PACKAGES_DIR="/packages/$(uname -v | cut -f2 -d' ')/$(uname -p)/All"
if [ -e "$PACKAGES_DIR" ]
then
	echo "Installing pkgin..."
	if ! sh -c "cp $PACKAGES_DIR/pkgin-* $PACKAGES_DIR/pkg_install-* $PACKAGES_DIR/libarchive-* /mnt/tmp &&
	 chroot /mnt pkg_add /tmp/pkgin-*"; then
        echo "Optional pkgin installation failed; install pkgin after boot." >&2
    fi
	rm -f /mnt/tmp/*

	# Save name of CD drive
	cddrive=$(mount | grep ' on / ' | cut -f1 -d' ')
	echo "cddrive=$cddrive" >>/mnt/usr/etc/rc.package ||
        echo "Optional package configuration could not be saved." >&2
else
	echo "Package dir not found, skipping pkgin installation..."
fi

# Do not retain a working directory below the install target.
cd / || exit 1
echo "Synchronizing installed filesystems..."
sync || exit 1

# The ESP goes live only after all installed filesystems unmount cleanly.
if [ -n "$uefi_disk" ]; then
    if [ "$uefi_mode" = U ]; then
        mkdir -p /mnt/usr/adm || exit 1
        cp "$uefi_backup" /mnt/usr/adm/minix-efi-previous.img || exit 1
        cmp -s "$uefi_backup" /mnt/usr/adm/minix-efi-previous.img || exit 1
    fi
    echo "Unmounting installed filesystems..."
    setup_unmount_owned home && setup_unmount_owned usr && setup_unmount_owned root || exit 1
    if [ "$uefi_gpt" = yes ]; then esp=${uefi_disk}p0; else esp=${uefi_disk}p1; fi
    uefi_disk_is_unmounted || exit 1
    [ "$(devsize "$esp")" = "$uefi_esp_sectors" ] || exit 1
    if [ "$uefi_mode" = U ]; then
        if [ "$uefi_gpt" = yes ]; then
            uefi_gpt_reinstall_ready || exit 1
        else
            uefi_mbr_reinstall_ready || exit 1
        fi
    fi
    echo "Writing and verifying the EFI system partition on $esp..."
    uefi_write_payload "$esp" "$uefi_payload" "${uefi_backup:-}" || exit 1
    if [ "$uefi_mode" = U ]; then
        if [ "$uefi_gpt" = yes ]; then
            uefi_gpt_reinstall_ready || exit 1
        else
            uefi_mbr_reinstall_ready || exit 1
        fi
    fi
    echo "UEFI system partition installed and verified on $esp."
else
    setup_unmount_owned home && setup_unmount_owned usr && setup_unmount_owned root || exit 1
fi

echo "
Please type 'shutdown -r now' to exit MINIX 3 and reboot. To boot into
your new system, you might have to remove the installation media.

This ends the MINIX 3 setup script.  You may want to take care of post
installation steps, such as local testing and configuration.

Please consult the user manual for more information.

"
