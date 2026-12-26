#!/bin/sh

set -eu
LC_ALL=C
export LC_ALL
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM

# Enumerate the same recursive production source inputs, checking find
# and every actual file read. A grep miss is normal; a grep error is not.
find ../lib/libc/sys ../lib/libsys -type f -name '*.c' > "$work/files"
test -s "$work/files"
while IFS= read -r path; do
    test -r "$path"
    if grep -En '((_syscall|_taskcall)\([^,][^,]*,[ 	]*|_kernel_call\()[A-Z_][A-Z0-9_]*,[ 	]*&m\)' "$path" > "$work/matches"; then
        while IFS= read -r match; do
            printf '%s:%s\n' "$path" "${match%%:*}"
        done < "$work/matches"
    else
        test "$?" -eq 1
    fi
done < "$work/files" > "$work/calls"

# Preserve the established declaration and reused-message boundaries.
# Intermediate reads are each checked before their results are interpreted.
pathprev=
linecallprev=0
while IFS=: read -r path linecall; do
    head -n "$linecall" "$path" > "$work/prefix"
    if grep -En 'message[ 	][ 	]*m;' "$work/prefix" > "$work/declarations"; then
        linemsg=$(awk -F: 'END {print $1}' "$work/declarations")
        if [ "$path" = "$pathprev" ] && [ "$linemsg" -le "$linecallprev" ]; then
            linemsg=$linecallprev
        fi
        callline=$(tail -n 1 "$work/prefix")
        callname=$(printf '%s\n' "$callline" | sed 's/.*[ 	(,]\([A-Z_][A-Z0-9_]*\),[ 	]*&m).*/\1/')
        linelast=$((linecall - 1))
        linecount=$((linelast - linemsg))
        test "$linecount" -ge 0
        head -n "$linelast" "$path" > "$work/before"
        tail -n "$linecount" "$work/before" > "$work/body"
        awk -v call="$callname" '
            {gsub(/\t/, " ")}
            /^ *m\.[A-Za-z_][A-Za-z0-9_]* *=/ {
                sub(/^ *m\./, ""); sub(/ *=.*/, "")
                print "IDENT(" call ", " $0 ")"
            }
        ' "$work/body"
    else
        test "$?" -eq 1
    fi
    pathprev=$path
    linecallprev=$linecall
done < "$work/calls" > "$work/raw"
test -s "$work/raw"
sort -u "$work/raw"
