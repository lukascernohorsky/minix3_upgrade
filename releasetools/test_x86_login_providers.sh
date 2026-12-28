#!/bin/sh
# Inspect actual linked CSU, IPC and application providers after section GC.
set -eu
[ "$#" -eq 1 ] || exit 2
export LC_ALL=C
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
for app in rcorder login sleep sysenv expr stty; do
    case "$app" in
        rcorder) need='open fopen fparseln';;
        login) need='__getpwnam50 getpass crypt __bcrypt __login50 initgroups setgroups setgid setuid execve';;
        sleep) need=__nanosleep50;;
        sysenv) need=svrctl;;
        expr) need='regcomp regexec';;
        stty) need='ioctl tcgetattr tcsetattr';;
    esac
    "${NM:-nm}" -P "$1/$app.elf" > "$work/symbols"
    for sym in main _start _libc_init _syscall _ipc_sendrec_intr read write _exit $need; do
        awk -v sym="$sym" '$1==sym && $2~/^[TW]$/ {n++} END{exit n!=1}' "$work/symbols" ||
            { echo "$app: missing provider $sym" >&2; exit 1; }
    done
    grep -Eq '^_minix_ipcvecs [DB] ' "$work/symbols"
    "${READELF:-readelf}" -hW "$1/$app.elf" > "$work/header"
    entry=$(awk '/Entry point address:/{print $4}' "$work/header")
    "${READELF:-readelf}" -lW "$1/$app.elf" > "$work/segments"
    awk '$1=="LOAD"{print $3,$5,$6,$7,$8}' "$work/segments" > "$work/loads"
    code=no; data=no
    while read -r addr filesz memsz flags extra; do
        test "$((memsz))" -ge "$((filesz))"
        if [ "$flags $extra" = "R E" ] && [ "$((entry))" -ge "$((addr))" ] &&
            [ "$((entry))" -lt "$((addr+filesz))" ]; then code=yes; fi
        if [ "$flags" = RW ]; then data=yes; fi
    done < "$work/loads"
    test "$code" = yes
    test "$data" = yes
done
echo 'PASS: static provider and load segment checks for six applications'
