#!/bin/sh

set -eu
LC_ALL=C
export LC_ALL
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM

# The two real inputs are distinct; never silently accept a missing one.
awk '
    {gsub(/[ \t]+/, " "); sub(/^# /, "#")}
    /^#define [A-Z_][A-Z0-9_]* \((PM|VFS)_BASE \+ *[0-9]+\)/ {
        print "IDENT(" $2 ")"
    }
' ../include/minix/callnr.h > "$work/callnr"
awk '
    {gsub(/[ \t]+/, " "); sub(/^# /, "#")}
    /^#define [A-Z_][A-Z0-9_]* \( ?([A-Z0-9_]+_BASE|KERNEL_CALL) ?\+[A-Za-z0-9_ +]+\)/ {
        print "IDENT(" $2 ")"
    }
' ../include/minix/com.h > "$work/com"
test -s "$work/callnr"
test -s "$work/com"
sort "$work/callnr" "$work/com"
