#!/bin/sh
# Private disposable bootqa home on the qualification-only RAM filesystem.
# Neither an installer nor a storage device test.
set -eu
work=
cleanup() {
    rc=$?
    trap - 0
    if [ -n "$work" ]; then cd "$HOME" && rm -r "$work" || rc=1; fi
    if [ "$rc" -ne 0 ]; then echo ARCHIVEQA_FAILED; fi
    exit "$rc"
}
trap cleanup 0
echo ARCHIVEQA_START
[ "$(id -u)" = 1001 ]
[ "$HOME" = /home/bootqa ]
cd "$HOME"
for tool in gzip pax; do test -x "/archiveqa/$tool"; done
PATH=/archiveqa:/bin:/usr/bin; export PATH
umask 077
name=.archiveqa-$$
mkdir "$name"
work=$name
cd "$work"
echo ARCHIVEQA_HOME_OK
printf '%s\n' 'MINIX native archive fixture' > payload
/archiveqa/pax -w -O -x ustar -b 1024 -f fixture.tar payload
echo ARCHIVEQA_TAR_OK
/archiveqa/gzip -c fixture.tar > fixture.tgz
/archiveqa/gzip -t fixture.tgz
/archiveqa/gzip -dc fixture.tgz > decoded.tar
echo ARCHIVEQA_GZIP_OK
# Both decoded TAR and the native pax gzip pipe must restore the exact
# ordinary one-line payload. Check bytes as well as command substitution
# to catch missing or extra trailing newline(s).
mkdir plain out
(cd plain && /archiveqa/pax -Or -f ../decoded.tar)
echo ARCHIVEQA_PLAIN_OK
(cd out && /archiveqa/pax -Orz -f ../fixture.tgz)
echo ARCHIVEQA_PAX_Z_OK
for file in plain/payload out/payload; do
    test "$(wc -c < "$file")" -eq "$(wc -c < payload)"
    test "$(cat "$file")" = 'MINIX native archive fixture'
done
echo ARCHIVEQA_COMPARE_OK
cd "$HOME"
rm -r "$work"
test ! -e "$work"
work=
trap - 0
echo ARCHIVEQA_OK
