#!/bin/sh
# Cross-check the filtered observer against single-vCPU x86 TCG execution.
# Trace ... [cs_base/pc/flags/cflags], low two bits of hflags are CPL.
set -eu
[ "$#" -eq 4 ] || { echo "usage: $0 ELF_DIR OBSERVER rc|console|login TCG_LOG" >&2; exit 2; }
export LC_ALL=C
here=$(cd "$(dirname "$0")" && pwd -P)
sh "$here/check_amd64_login_trace.sh" "$1" "$2" "$3" >/dev/null
awk '
NR==FNR {if ($4=="user-pc") expected[++n]=$5; next}
/^Trace 0: / {
    if (!match($0,/\[[[:xdigit:]]+\/[[:xdigit:]]+\/[[:xdigit:]]+\/[[:xdigit:]]+\]/)) next
    split(tolower(substr($0,RSTART+1,RLENGTH-2)),f,"/")
    sub(/^0+/,"",f[2])
    if (f[1]~/^0+$/ && f[3]~/[37bf]$/ && ("x" f[2])==("x" expected[i+1])) i++
}
END {if (!n || i!=n) exit 1; print "PASS: observer sequence and ordered CPL3 TCG addresses agree"}' "$2" "$4"
