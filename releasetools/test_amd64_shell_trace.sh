#!/bin/sh
# Parser unit tests only. These fixtures are never guest evidence.
set -eu
[ "$#" -eq 1 ] || exit 2
d=$(cd "$1" && pwd -P)
here=$(cd "$(dirname "$0")" && pwd -P)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
cd "$work"
sym()
{
    "${NM:-nm}" -P "$d/$1.elf" | awk -v name="$2" '$1==name && $2=="T"{print $3}'
}
cat > unit <<END
QEMU amd64
1 2 1 exec-commit /bin/sh 1
2 2 1 user-pc $(sym sh _start) 3
3 2 1 user-pc $(sym sh main) 3
4 2 1 read-done /etc/rc 2048
5 2 1 user-pc $(sym sh parsecmd) 3
6 3 2 exec-commit /usr/libexec/getty 1
7 3 2 user-pc $(sym getty _start) 3
8 3 2 user-pc $(sym getty main) 3
9 3 2 write-done /dev/console 6
10 3 2 read-done /dev/console 1
END
check() { sh "$here/check_amd64_shell_trace.sh" "$d" "$1"; }
check unit >/dev/null
for change in '3d' '4s/ 3$/ 0/' '5s/2048/0/' '6s/2 1/2 2/' '7s/exec-commit/request/' '10d' '11d' '11s/console/null/' '2s/exec-commit/marker/' '4s/user-pc [^ ]*/user-pc 0/'; do
 sed "$change" unit >reject
 if check reject >/dev/null;then echo "accepted invalid trace mutation $change" >&2;exit 1;fi
done
# A symbol reader that emits valid records but exits unsuccessfully must
# not be hidden by the awk consumer. This is a local parser fixture.
NM_ORIGINAL=$(command -v "${NM:-nm}")
export NM_ORIGINAL
cat > "$work/nm-fail" <<'SH'
#!/bin/sh
"$NM_ORIGINAL" "$@"
exit 1
SH
chmod +x "$work/nm-fail"
if NM="$work/nm-fail" check unit >/dev/null; then
    echo "accepted trace after symbol tool failed" >&2
    exit 1
fi
echo "PASS: observer parser unit tests only (no guest execution)"
