#!/bin/sh
# Test actual installed-system seed rotation, using only private mock data.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
awk '/^save_random_state\(\)/{p=1;n++} p{print} p&&/^\)$/{p=0;exit} END{if(n!=1)exit 1}' "$root/etc/usr/rc" > "$work/helper.sh"
. "$work/helper.sh"
stat() {
    test "$#" = 3 && test "$1" = -f && test "$2" = %z || return 2
    wc -c < "$3"
}
dd() {
    test "$#" = 4 && test "$1" = if=/dev/random && test "$3" = bs=1024 && test "$4" = count=1 || return 2
    case ${mode:-ready} in
        short) command dd if=/dev/zero "$2" bs=17 count=1 2>/dev/null;;
        error) command dd if=/dev/zero "$2" bs=1024 count=1 2>/dev/null; return 1;;
        *) command dd if=/dev/zero "$2" bs=1024 count=1 2>/dev/null;;
    esac
}
chmod() { [ "${mode:-}" != chmod-error ] && command chmod "$@"; }
mv() { [ "${mode:-}" != rename-error ] && command mv "$@"; }
seed=$work/random.dat
printf 'previous private fixture\n' > "$work/old"
cp "$work/old" "$seed"
for invalid in short error chmod-error rename-error; do
    if mode=$invalid save_random_state "$seed"; then exit 1; fi
    cmp "$seed" "$work/old"
    test -z "$(find "$work" -name '.random.dat.*' -print)"
done
save_random_state "$seed"
test "$(wc -c < "$seed")" -eq 1024
# Linux/FreeBSD host-test stat variants; production helper uses MINIX stat.
permissions=$(command stat -c %a "$seed" 2>/dev/null || command stat -f %Lp "$seed")
test "$permissions" = 600
rm "$seed"
if mode=short save_random_state "$seed"; then exit 1; fi
test ! -e "$seed"
ln -s "$work/old" "$seed"
save_random_state "$seed"
test ! -L "$seed"
test "$(cat "$work/old")" = 'previous private fixture'
test -z "$(find "$work" -name '.random.dat.*' -print)"
if grep -Eq 'cat.* /bin/sh.* /dev/(u?random)|date.* /dev/(u?random)' "$root/etc/usr/rc"; then exit 1; fi
printf '%s\n' 'PASS: actual installed seed rotation preserves prior state on short read and I/O or publication failure, private permissions and no public fallback'
