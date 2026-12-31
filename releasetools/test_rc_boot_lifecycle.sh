#!/bin/sh
# Exercise exact ordinary rc functions in a local model. No guest startup,
# real process signal, mounted filesystem or device is touched.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
extract()
{
    awk -v name="$1" '$0==name"()" {active=1; found++}
        active {print}
        active && $0=="}" {active=0; done++}
        END {if(found!=1 || done!=1 || active) exit 1}' "$2"
}
extract rc_select_worker_pid "$root/etc/rc" > "$tmp/helpers"
extract rc_start_ordered_scripts "$root/etc/rc" >> "$tmp/helpers"
extract free_unused_boot_ramdisk "$root/etc/rc.minix" >> "$tmp/helpers"
extract read_root_service_record "$root/etc/rc.minix" >> "$tmp/helpers"
extract rc_worker_metadata "$root/etc/rc" >> "$tmp/helpers"
extract rc_finish "$root/etc/rc" >> "$tmp/helpers"
extract minixrc_start "$root/etc/rc.d/minixrc" >> "$tmp/helpers"
. "$tmp/helpers"
# The real writer must not depend on process argument visibility.
(
    rc_metadata_prefix='rc:1:metadata:'
    exec 9>"$tmp/direct"
    rc_worker_metadata start
    rc_finish 0
)
printf '%s\n' rc:1:metadata:start rc:1:metadata:exit:0 >"$tmp/expected"
cmp "$tmp/expected" "$tmp/direct"
if (exec 9>&-; rc_metadata_prefix=test; rc_finish 0) 2>/dev/null; then
    echo "closed metadata descriptor accepted" >&2
    exit 1
fi
cat > "$tmp/ps" <<'PS'
#!/bin/sh
printf '%s\n' "$fixture_ps"
exit "$fixture_ps_status"
PS
chmod 0700 "$tmp/ps"
PATH="$tmp:$PATH"; export PATH
export fixture_ps fixture_ps_status
kill()
{
    test "$#" -eq 2 && test "$1" = -0 || return 99
    printf '%s\n' "$2" >> "$tmp/kill"
    return "$fixture_kill_status"
}
pidcase()
{
    fixture_ps=$1; fixture_ps_status=$2; fixture_kill_status=$3
    : > "$tmp/kill"
    rc_select_worker_pid
    test "$rc_worker_known" = "$4"
    if [ "$4" = yes ]; then
        test "$RC_PID" = "$5" && test "$(cat "$tmp/kill")" = "$5"
    else
        test "$RC_PID" = "$$"
        if [ "$fixture_kill_status" -eq 0 ]; then test ! -s "$tmp/kill"; fi
    fi
}
pidcase '   99999   ' 0 0 yes 99999
pidcase '99999' 1 0 no ''
pidcase 'no process' 0 0 no ''
pidcase '1' 0 0 no ''
pidcase "$$" 0 0 no ''
pidcase '99 99' 0 0 no ''
pidcase '99999' 0 1 no ''
# Observe core status without running any actual rc script.
run_rc_script()
{
    printf '%s\n' "$1" >> "$tmp/scripts"
    case "$1" in
      minixrc|/etc/rc.d/minixrc) return "$fixture_core_status" ;;
      optional) return 7 ;;
      *) return 0 ;;
    esac
}
rc_worker_metadata() { printf '%s\n' "$1" >> "$tmp/metadata"; }
files='optional /etc/rc.d/minixrc later'
fixture_core_status=0
rc_start_ordered_scripts
test "$(wc -l < "$tmp/scripts" | tr -d ' ')" = 3
grep -Fxq 'cmd-status:optional:7' "$tmp/metadata"
: > "$tmp/scripts"; : > "$tmp/metadata"
fixture_core_status=8
result=0; rc_start_ordered_scripts || result=$?
test "$result" = 8
test "$(wc -l < "$tmp/scripts" | tr -d ' ')" = 2
grep -Fxq 'cmd-status:/etc/rc.d/minixrc:8' "$tmp/metadata"
# An incomplete or duplicate startup order cannot reach multiuser.
# Refuse before calling even the first optional script.
for invalid in '' 'optional later' 'minixrc optional /etc/rc.d/minixrc'; do
    files=$invalid
    : > "$tmp/scripts"; : > "$tmp/metadata"
    result=0
    rc_start_ordered_scripts 2>"$tmp/order-error" || result=$?
    test "$result" = 1
    test ! -s "$tmp/scripts"
    test ! -s "$tmp/metadata"
    grep -Fq 'expected one MINIX startup bridge' "$tmp/order-error"
done
# The bare bridge name is accepted, as is its installed pathname.
files='minixrc later'
fixture_core_status=0
rc_start_ordered_scripts
test "$(cat "$tmp/scripts")" = "$(printf '%s
' minixrc later)"
# Core bridge returns exact rc.minix error rather than signaling a PID.
fixture_core_status=8
sh() { return "$fixture_core_status"; }
result=0; minixrc_start 2>"$tmp/bridge" || result=$?
test "$result" = 8
grep -Fq 'start exited 8' "$tmp/bridge"
unset -f sh
# Root safety cases: every device operation goes through a local recorder.
printroot()
{
    test "$#" -eq 1 && test "$1" = -r || return 99
    printf '%s\n' "$fixture_root"
    return "$fixture_root_status"
}
umount()
{
    test "$#" -eq 1 && test "$1" = /dev/imgrd || return 99
    printf '%s\n' unmount >> "$tmp/ops"
    return "$fixture_umount_status"
}
ramdisk()
{
    test "$#" -eq 2 && test "$1" = 0 && test "$2" = /dev/imgrd || return 99
    printf '%s\n' free >> "$tmp/ops"
    return 0
}
rootcase()
{
    fixture_root=$1; fixture_root_status=$2; fixture_umount_status=$3
    : > "$tmp/ops"
    result=0; free_unused_boot_ramdisk 2>"$tmp/root-log" || result=$?
    test "$result" = "$4"
    test "$(tr '\n' ' ' < "$tmp/ops")" = "$5"
}
rootcase /dev/imgrd 0 0 0 ''
rootcase /dev/c0d0p0s0 0 0 0 'unmount free '
rootcase /dev/c0d0p0s0 0 1 0 'unmount '
rootcase '' 1 0 1 ''
rootcase unknown 0 0 1 ''
rootcase "/dev/imgrd wrong" 0 0 1 ""
grep -Fq 'fsck -x / $fflag $fsckopts || exit $?' "$root/etc/rc.minix"
grep -Fq 'mount -a || exit $?' "$root/etc/rc.minix"
echo 'PASS: rc optional worker identity, mandatory bridge failure, and safe boot-ramdisk lifecycle'
# The exact worker completion function writes explicit metadata before exit.
# No child can turn failed metadata or a nonzero worker status into success.
finishcase()
{
    fixture_status=$1; fixture_metadata=$2
    : > "$tmp/finish"
    result=0
    (
        rc_worker_metadata() {
            printf '%s\n' "$1" >> "$tmp/finish"
            return "$fixture_metadata"
        }
        trap 'rc_finish "$?"' 0
        rc_finish "$fixture_status"
    ) || result=$?
    test "$result" = "$3"
    test "$(cat "$tmp/finish")" = "exit:$fixture_status"
}
finishcase 0 0 0
finishcase 7 0 7
finishcase 0 1 1
: > "$tmp/finish"
result=0
(
    rc_worker_metadata() { printf '%s\n' "$1" >> "$tmp/finish"; }
    trap 'rc_finish "$?"' 0
    exit 9
) || result=$?
test "$result" = 9
test "$(cat "$tmp/finish")" = exit:9
recordcase()
{
    printf '%s\n' "$1" > "$tmp/mtab"
    result=0
    read_root_service_record "$tmp/mtab" || result=$?
    test "$result" = "$2"
    if [ "$result" = 0 ]; then
        test "$rootfs:$roottype" = "$3"
    fi
}
recordcase '/dev/imgrd on / type mfs (rw)' 0 fs_imgrd:mfs
recordcase '/dev/bootramdisk on / type mfs (ro)' 0 fs_imgrd:mfs
recordcase '/dev/c0d0p0s0 on / type mfs (rw)
/dev/c0d0p0s1 on /home type mfs (rw)' 0 fs_c0d0p0s0:mfs
recordcase '/dev/imgrd on /home type mfs (rw)' 1 ''
recordcase '/dev/imgrd on / type mfs (rw)
/dev/c0d0p0s0 on / type mfs (rw)' 1 ''
recordcase '/dev/imgrd on / type /not-a-type (rw)' 1 ''
recordcase '/dev/imgrd on / type mfs rw' 1 ''
echo 'PASS: explicit worker completion and actual root mount-table record selection'

# Test the production service startup helpers with inert recorders.
for fn in start_debug_fkeys configure_boot_services initialize_boot_clock; do
    extract "$fn" "$root/etc/rc.minix" > "$tmp/$fn"
    . "$tmp/$fn"
done
read_boot_param()
{
    test "$1" = debug_fkeys || return 99
    boot_param_present=$fixture_debug_present
    boot_param_value=$fixture_debug_value
    return "$fixture_debug_lookup"
}
up()
{
    printf '%s\n' "up:$*" >> "$tmp/ops"
    return "$fixture_up"
}
debugcase()
{
    fixture_debug_present=$1; fixture_debug_value=$2
    fixture_debug_lookup=$3; fixture_up=$4
    : > "$tmp/ops"
    result=0; start_debug_fkeys 2>"$tmp/error" || result=$?
    test "$result" = "$5"
    test "$(cat "$tmp/ops")" = "$6"
}
debugcase no '' 0 0 0 ''
debugcase yes 0 0 0 0 ''
debugcase yes 1 0 0 0 'up:-n is -period 5HZ'
debugcase yes 1 0 7 7 'up:-n is -period 5HZ'
debugcase yes '' 0 0 1 ''
debugcase yes 2 0 0 1 ''
debugcase no '' 1 0 1 ''

edit()
{
    printf '%s\n' "edit:$1" >> "$tmp/ops"
    if [ "$1" = "$fixture_fail_label" ]; then return 7; fi
    return 0
}
cat > "$tmp/minix-service" <<'STUB'
#!/bin/sh
[ "$#" -eq 5 ] && [ "$1" = -c ] && [ "$2" = edit ] &&
[ "$3" = /service/mfs ] && [ "$4" = -label ] && [ "$5" = fs_imgrd ] || exit 99
printf '%s\n' 'edit:root' >> "$FIXTURE_OPS"
exit "$FIXTURE_ROOT_STATUS"
STUB
chmod 0700 "$tmp/minix-service"
FIXTURE_OPS=$tmp/ops; export FIXTURE_OPS FIXTURE_ROOT_STATUS
printf '%s\n' '/dev/imgrd on / type mfs (rw)' > "$tmp/mtab"
labels='rs vm pm sched vfs ds tty memory mib pfs init'
for fixture_fail_label in $labels; do
    : > "$tmp/ops"
    FIXTURE_ROOT_STATUS=0; result=0
    configure_boot_services "$tmp/mtab" 2>"$tmp/error" || result=$?
    test "$result" = 7
    test "$(tail -n1 "$tmp/ops")" = "edit:$fixture_fail_label"
    grep -Fxq "MINIX boot progress: configuring service $fixture_fail_label" "$tmp/error"
    if grep -Fxq "MINIX boot progress: configured service $fixture_fail_label" "$tmp/error"; then exit 1; fi
    grep -Fxq "MINIX boot: cannot configure service $fixture_fail_label (status 7)" "$tmp/error"
done
fixture_fail_label=none
: > "$tmp/ops"
FIXTURE_ROOT_STATUS=0
configure_boot_services "$tmp/mtab" 2>"$tmp/error"
test "$(wc -l < "$tmp/ops" | tr -d ' ')" = 12
test "$(tail -n1 "$tmp/ops")" = edit:root
test "$(grep -c '^MINIX boot progress: configuring ' "$tmp/error")" = 12
test "$(grep -c '^MINIX boot progress: configured ' "$tmp/error")" = 12
grep -Fxq 'MINIX boot progress: configured root service fs_imgrd' "$tmp/error"
: > "$tmp/ops"
FIXTURE_ROOT_STATUS=9; result=0
configure_boot_services "$tmp/mtab" 2>"$tmp/error" || result=$?
test "$result" = 9
grep -Fxq 'MINIX boot progress: configuring root service fs_imgrd' "$tmp/error"
if grep -Fxq 'MINIX boot progress: configured root service fs_imgrd' "$tmp/error"; then exit 1; fi
grep -Fxq 'MINIX boot: cannot configure root service fs_imgrd (status 9)' "$tmp/error"
: > "$tmp/mtab"; : > "$tmp/ops"; result=0
configure_boot_services "$tmp/mtab" 2>"$tmp/error" || result=$?
test "$result" = 1
test "$(wc -l < "$tmp/ops" | tr -d ' ')" = 11

readclock() { printf '%s\n' "readclock:$*" >> "$tmp/ops"; return "$fixture_rtc"; }
efi_fallback_clock() { printf '%s\n' firmware >> "$tmp/ops"; return "$fixture_efi"; }
date() { printf '%s\n' "date:$*" >> "$tmp/ops"; return "$fixture_date"; }
clockcase()
{
    fixture_up=$1; fixture_rtc=$2; fixture_efi=$3; fixture_date=$4
    : > "$tmp/ops"; result=0
    initialize_boot_clock 2>"$tmp/error" || result=$?
    test "$result" = "$5"
    test "$(tr '\n' ' ' < "$tmp/ops")" = "$6"
}
clockcase 0 0 0 0 0 'up:readclock.drv readclock:-q '
clockcase 0 1 0 0 0 'up:readclock.drv readclock:-q firmware '
clockcase 1 0 0 0 0 'up:readclock.drv firmware '
clockcase 1 0 1 0 0 'up:readclock.drv firmware date:-n 201301010000 '
clockcase 0 1 1 5 5 'up:readclock.drv readclock:-q firmware date:-n 201301010000 '
echo 'PASS: explicit debug opt-in, 11 required service failure positions, root status and clock fallback (26 cases)'
