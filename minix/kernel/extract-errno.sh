#!/bin/sh

set -eu
LC_ALL=C
export LC_ALL
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM

# Preserve the existing identifier selection, but check the actual input
# read and sorting separately instead of masking a failed pipeline.
awk '
    {gsub(/[ \t]+/, " "); sub(/^# /, "#")}
    /^#define [A-Z_][A-Z0-9_]* \( ?_SIGN ?[0-9]+ ?\)/ && $2 !~ /ELAST/ {
        print "IDENT(" $2 ")"
    }
' ../../sys/sys/errno.h > "$work/raw"
test -s "$work/raw"
sort "$work/raw"
