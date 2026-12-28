#!/bin/sh
# Accept only correlated observer records, never guest serial messages.
# See AMD64-NATIVE-LINK-CLOSURE for the observer contract.
set -eu
[ "$#" -eq 2 ] || { echo "usage: $0 USERLAND_DIRECTORY OBSERVER_TRACE" >&2; exit 2; }
export LC_ALL=C
grep -Ex 'ELF64 IPC(56|120)' "$1/profile" >/dev/null
symbol()
{
    symbols=$("${NM:-nm}" -P "$1") || return 1
    printf '%s\n' "$symbols" | awk -v sym="$2" '
        $1==sym && $2=="T" {n++; print tolower($3)}
        END {exit n!=1}'
}
shstart=$(symbol "$1/sh.elf" _start)
shmain=$(symbol "$1/sh.elf" main)
parser=$(symbol "$1/sh.elf" parsecmd)
gtstart=$(symbol "$1/getty.elf" _start)
gtmain=$(symbol "$1/getty.elf" main)
# Input comes from a trusted host observer. Each exec has a fresh serial.
# Bind user-mode PC samples to the actual linked ELF symbols.
awk -v ss="$shstart" -v sm="$shmain" -v sp="$parser" -v gs="$gtstart" -v gm="$gtmain" '
function reject() {bad=1; print "unexpected evidence at line " NR; exit 1}
function pc(addr) {return $4=="user-pc" && $5==addr && $6=="3"}
NR==1 {if ($1!="QEMU" || $2!="amd64" || NF!=2) reject(); next}
{
    if (NF!=6 || $1 !~ /^[1-9][0-9]*$/ || $1<=seq || $2 !~ /^[1-9][0-9]*$/ ||
        $2<2 || $3 !~ /^[1-9][0-9]*$/) reject()
    seq=$1
    if (state==0 && $4=="exec-commit" && $5=="/bin/sh" && $6==1) {
        pid=$2; serial=$3; state=1; next
    }
    if (state==5 && $4=="exec-commit" && $5=="/usr/libexec/getty" &&
        $6==1 && $3>serial) {pid=$2; serial=$3; state=6; next}
    if ($2!=pid || $3!=serial) reject()
    if (state==1 && pc(ss)) state=2
    else if (state==2 && pc(sm)) state=3
    else if (state==3 && $4=="read-done" && $5=="/etc/rc" && $6~/^[1-9][0-9]*$/) state=4
    else if (state==4 && pc(sp)) state=5
    else if (state==6 && pc(gs)) state=7
    else if (state==7 && pc(gm)) state=8
    else if (state==8 && $4=="write-done" && $5=="/dev/console" && $6~/^[1-9][0-9]*$/) state=9
    else if (state==9 && $4=="read-done" && $5=="/dev/console" && $6~/^[1-9][0-9]*$/) state=10
    else reject()
}
END {if (bad || state!=10) exit 1; print "PASS: observer sequence consistent with shell, rc parsing and getty I/O"}' "$2"
