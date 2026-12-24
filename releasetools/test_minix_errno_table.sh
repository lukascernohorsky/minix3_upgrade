#!/bin/sh
# Check the ordinary public MINIX errno data against the checked-in table.
# No runtime loader or service-internal error mapping is changed here.
set -eu
cd "$(dirname "$0")/.."
LC_ALL=C awk '
FNR == NR {
    if ($1 == "#define" && $2 == "ELAST" && $3 == "(_SIGN") {
        standard_end = $4 + 0
        finished = 1
    }
    if (!finished && $1 == "#define" && $2 ~ /^E[A-Z0-9_]+$/ &&
        $3 == "(_SIGN" && $4 ~ /^[0-9]+$/ && $5 == ")") {
        n = $4 + 0
        desc = $0
        sub(/^.*\/\*[[:space:]]*/, "", desc)
        sub(/[[:space:]]*\*\/[[:space:]]*$/, "", desc)
        name[n] = $2
        message[n] = desc
        count++
    }
    next
}
$0 ~ /^[[:space:]]*"/ && $0 ~ /\/\* [0-9]+ - E[A-Z0-9_]+ \*\// {
    line = $0
    sub(/^.*\/\* /, "", line)
    split(line, f, " ")
    n = f[1] + 0
    split($0, value, "\"")
    if (n != rows) {
        printf "Unexpected table entry %d at row %d\n", n, rows > "/dev/stderr"
        bad = 1
    }
    rows++
    if (n > 0 && n <= standard_end &&
        (name[n] != f[3] || message[n] != value[2])) {
        printf "Mismatch in ordinary errno %d (%s)\n", n, f[3] > "/dev/stderr"
        bad = 1
    }
    if (n == 0 && (f[3] != "ENOERROR" || value[2] != "Undefined error: 0"))
        bad = 1
    if (n == 97 && (f[3] != "EOWNERDEAD" || value[2] != "Previous owner died"))
        bad = 1
    if (n == 98 && (f[3] != "ENOTRECOVERABLE" || value[2] != "State not recoverable"))
        bad = 1
}
END {
    if (bad || standard_end != 96 || count != standard_end || rows != 99) {
        printf "Unexpected errno table: ELAST=%d, standard=%d, rows=%d\n",
            standard_end, count, rows > "/dev/stderr"
        exit 1
    }
    print "PASS: 96 ordinary MINIX errno messages match target header; 99 historical table entries retained"
}
' sys/sys/errno.h lib/libc/gen/errlist.c
