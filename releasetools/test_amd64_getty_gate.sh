#!/bin/sh
# Host regression for the actual getty observation predicates. No guest
# execution is claimed here; test.sh uses real QEMU serial streams.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' 0
trap 'exit 1' HUP INT TERM
awk '/^boot_getty_observed\(\)/{p=1} /^boot\(\)/{p=0;found=1} p{print} END{if(!found)exit 1}' "$root/releasetools/amd64_transfer/test.sh" > "$tmp/helpers"
. "$tmp/helpers"
out=$tmp
boot_ram=512
boot_expected='NATIVE: REAL SHELL RUNCOM FILES OK'
: > "$out/$boot_ram.log"
: > "$out/$boot_ram.tty1.log"
: > "$out/$boot_ram.tty2.log"
export AMD64_TRANSFER_GETTY_CHECK=yes
# Exercise the getty-only phase first, independently of the caller's phase.
export AMD64_TRANSFER_LOGIN_REEXEC_CHECK=no
export AMD64_TRANSFER_AUTH_SHELL_CHECK=no
if boot_done; then exit 1; fi
printf '%s\n' "$boot_expected" > "$out/$boot_ram.log"
if boot_done; then exit 1; fi
printf 'login: ' > "$out/$boot_ram.tty1.log"
if boot_done; then exit 1; fi
printf 'NATIVE: REAL GETTY CPL3 KERNEL GATE\n' >> "$out/$boot_ram.log"
boot_done
: > "$out/$boot_ram.tty1.log"
if boot_done; then exit 1; fi
printf 'diagnostic: login: failed\n' > "$out/$boot_ram.tty2.log"
if boot_done; then exit 1; fi
printf 'login: ' > "$out/$boot_ram.tty2.log"
boot_done
printf 'login: init: concurrent accounting diagnostic\r\n' > "$out/$boot_ram.tty2.log"
boot_done
printf 'minix login: ' > "$out/$boot_ram.tty2.log"
export AMD64_TRANSFER_LOGIN_REEXEC_CHECK=yes
if boot_done; then exit 1; fi
printf 'NATIVE: REAL GETTY LOGIN REEXEC CPL3\n' >> "$out/$boot_ram.log"
boot_done
export AMD64_TRANSFER_AUTH_SHELL_CHECK=yes
if boot_done; then exit 1; fi
printf '%s\n' 'HOST: BOOTQA UID 1001 VERIFIED' > "$out/$boot_ram.tty1.log"
if boot_done; then exit 1; fi
printf "%s\n" "HOST: BOOTQA UID 1001 VERIFIED" > "$out/$boot_ram.auth-result"
if boot_done; then exit 1; fi
printf 'NATIVE: REAL LOGIN SHELL REEXEC CPL3\n' >> "$out/$boot_ram.log"
boot_done
rm -f "$out/$boot_ram.auth-result"
if boot_done; then exit 1; fi
export AMD64_TRANSFER_AUTH_SHELL_CHECK=no
export AMD64_TRANSFER_LOGIN_REEXEC_CHECK=no
boot_done
: > "$out/$boot_ram.tty2.log"
export AMD64_TRANSFER_GETTY_CHECK=no
boot_done
echo 'PASS: real getty gate requires prior runcom, actual entered image and console login prompt'
