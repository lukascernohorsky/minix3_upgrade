#!/bin/sh
# Offline parser fixtures. Never feed these to a boot qualification job.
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
    "${NM:-nm}" -P "$d/$1.elf" > symbols
    awk -v sym="$2" '$1==sym && $2=="T"{print $3}' symbols
}
cat > trace <<END
QEMU amd64
1 2 1 exec-commit /bin/sh 1
2 2 1 user-pc $(sym sh _start) 3
3 2 1 user-pc $(sym sh main) 3
4 2 1 read-done /etc/rc 2048
5 2 1 user-pc $(sym sh parsecmd) 3
6 6 4 exec-commit /sbin/rcorder 2
7 6 4 user-pc $(sym rcorder main) 3
8 6 4 read-done /etc/rc.d/minixrc 100
9 6 4 exit normal 0
10 7 6 exec-commit /bin/sh 2
11 7 6 user-pc $(sym sh main) 3
12 7 6 read-done /etc/rc.minix 64
13 7 6 user-pc $(sym sh parsecmd) 3
14 7 6 exit normal 0
15 2 1 exit normal 0
16 8 8 exec-commit /usr/libexec/getty 1
17 8 8 user-pc $(sym getty _start) 3
18 8 8 user-pc $(sym getty main) 3
19 8 8 write-done /dev/console 6
20 8 8 read-done /dev/console 7
21 8 9 exec-commit /usr/bin/login -p
22 8 9 user-pc $(sym login _start) 3
23 8 9 user-pc $(sym login main) 3
24 8 9 read-done /etc/spwd.db 4096
25 8 9 user-pc $(sym login __bcrypt) 3
26 8 9 credentials 1001 1001
27 8 10 exec-commit /bin/sh -sh
28 8 10 user-pc $(sym sh _start) 3
29 8 10 user-pc $(sym sh main) 3
30 8 10 credentials 1001 1001
31 8 10 console-challenge 156720 /dev/console
32 8 10 read-done /dev/console 25
33 8 10 console-answer 156737 /dev/console
END
check() { sh "$here/check_amd64_login_trace.sh" "$d" "$1" "$2" >/dev/null; }
head -n 16 trace > rc
head -n 21 trace > console
check rc rc
check console console
check trace login
for change in '2s/exec-commit/request/' '3s/ 3$/ 0/' '5d' '7s/ 2$/ 5/' \
    '9s/ 100$/ 0/' '13s/rc.minix/rc/' '15s/ 0$/ 1/' '16s/ 0$/ 1/' \
    '19d' '20d' '21d' '22s/-p/-fp/' '23s/ 9 / 8 /' '25d' '26d' \
    '27s/1001/0/' '28s/ 8 / 9 /' '29d' '31s/1001/0/' '33d' \
    '34s/156737/156720/' '34d'; do
    sed "$change" trace > bad
    if check bad login; then echo "invalid fixture accepted: $change" >&2; exit 1; fi
done
awk '$4=="user-pc"{print "Trace 0: 0x1234 [0000/0000" $5 "/00000033/00000000]"}' trace > tcg
cross() { sh "$here/check_amd64_login_qemu.sh" "$d" trace login "$1" >/dev/null; }
cross tcg
sed 's/00000033/00000030/g' tcg > privileged
if cross privileged || cross trace; then exit 1; fi
echo 'PASS: rc, console and login parser unit tests only (no QEMU execution)'
