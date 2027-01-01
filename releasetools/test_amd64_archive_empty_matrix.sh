#!/bin/sh
# Actual disposable-file matrix. No guest authority or raw output exposure.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
for name in restore_diag_exact restore_diag_remove restore_empty_matrix; do
    awk -v n="$name" '$0 ~ "^" n "\\(\\)" {p=1;c++} p{print} p&&/^}/ {p=0;exit} END{if(c!=1)exit 1}' "$root/releasetools/amd64_transfer/archiveqa.sh" > "$work/$name"
    . "$work/$name"
done
mkdir "$work/plain"
cd "$work/plain"
# Inject success or failure for each builtin independently, but use actual
# ordinary files and external cat to check data, size and cleanup.
echo() {
    [ "$expect_e" = 1 ] || return 1
    command echo "$@"
}
printf() {
    case "$1" in
        '%s\n') [ "$expect_p" = 1 ] || return 1;;
        *) [ "$expect_l" = 1 ] || return 1;;
    esac
    command printf "$@"
}
for expect_e in 0 1; do for expect_p in 0 1; do
    for expect_l in 0 1; do for expect_c in 0 1; do
        if [ "$expect_c" = 1 ]; then
            command printf '%s\n' 'MINIX native archive fixture' > ../payload
        else
            rm -f ../payload
        fi
        restore_empty_matrix
        expected=RESTORE_EMPTY_E${expect_e}_P${expect_p}_L${expect_l}_C${expect_c}
        test "$reason" = "$expected"
        grep -F "\"ARCHIVEQA_CAUSE_$expected\"" "$root/releasetools/amd64_transfer/login_reexec_probe.c" >/dev/null
        for name in diag-echo diag-parent diag-literal diag-cat; do test ! -e "$name"; done
    done; done
done; done
command echo 'PASS: actual empty write diagnostic, all 16 combinations and cleanup; no original failure acceptance'
