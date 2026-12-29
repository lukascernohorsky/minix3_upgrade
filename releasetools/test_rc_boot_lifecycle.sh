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
extract minixrc_start "$root/etc/rc.d/minixrc" >> "$tmp/helpers"
. "$tmp/helpers"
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
      /etc/rc.d/minixrc) return "$fixture_core_status" ;;
      optional) return 7 ;;
      *) return 0 ;;
    esac
}
print_rc_metadata() { printf '%s\n' "$1" >> "$tmp/metadata"; }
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
# Core bridge returns exact rc.minix error rather than signaling a PID.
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
