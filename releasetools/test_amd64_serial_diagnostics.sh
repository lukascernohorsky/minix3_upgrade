#!/bin/sh
# Local inert serial-log fixtures, no guest execution.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
. "$root/amd64_transfer/serial_diagnostics.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
printf '%s\n' 'excluded old output' > "$work/512.tty1.log"
dd if=/dev/zero bs=8192 count=1 2>/dev/null | tr '\000' x >> "$work/512.tty1.log"
printf '\nordinary rc diagnostic\033\007\n' >> "$work/512.tty1.log"
printf '%s\n' 'ordinary second serial message' > "$work/512.tty2.log"
amd64_service_serial_diagnostics "$work/512" > "$work/actual"
grep -Fq 'Guest service serial tty1' "$work/actual"
grep -Fq 'Guest service serial tty2' "$work/actual"
grep -Fq 'ordinary rc diagnostic' "$work/actual"
grep -Fq 'ordinary second serial message' "$work/actual"
if grep -Fq 'excluded old output' "$work/actual"; then exit 1; fi
if LC_ALL=C grep -q "$(printf '\033')" "$work/actual"; then exit 1; fi
if LC_ALL=C grep -q "$(printf '\007')" "$work/actual"; then exit 1; fi
test "$(wc -c < "$work/actual")" -lt 8500
printf '%s\n' 'must not follow ordinary symlink fixture' > "$work/target"
rm "$work/512.tty1.log"
ln -s "$work/target" "$work/512.tty1.log"
: > "$work/512.tty2.log"
amd64_service_serial_diagnostics "$work/512" > "$work/empty"
test "$(grep -Fxc '(no captured output)' "$work/empty")" = 2
if grep -Fq 'must not follow' "$work/empty"; then exit 1; fi
amd64_service_serial_diagnostics "$work/absent" > "$work/absent.out"
test "$(grep -Fxc '(no captured output)' "$work/absent.out")" = 2
echo 'PASS: bounded ordinary service serial diagnostics, missing/empty/linked logs'
