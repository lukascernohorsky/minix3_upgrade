#!/bin/sh
# Private disposable bootqa home on the qualification-only RAM filesystem.
# Neither an installer nor a storage device test.
set -eu
[ "$(id -u)" = 1001 ]
[ "$HOME" = /home/bootqa ]
cd "$HOME"
for tool in gzip pax; do test -x "/archiveqa/$tool"; done
PATH=/archiveqa:/bin:/usr/bin; export PATH
umask 077
work=.archiveqa-$$
mkdir "$work"
trap 'cd "$HOME" && rm -r "$work"' 0
cd "$work"
printf '%s\n' 'MINIX native archive fixture' > payload
/archiveqa/pax -w -O -x ustar -b 1024 -f fixture.tar payload
/archiveqa/gzip -c fixture.tar > fixture.tgz
/archiveqa/gzip -t fixture.tgz
/archiveqa/gzip -dc fixture.tgz > decoded.tar
# Both decoded TAR and the native pax gzip pipe must restore the exact
# ordinary one-line payload. Check bytes as well as command substitution
# to catch missing or extra trailing newline(s).
mkdir plain out
(cd plain && /archiveqa/pax -Or -f ../decoded.tar)
(cd out && /archiveqa/pax -Orz -f ../fixture.tgz)
for file in plain/payload out/payload; do
    test "$(wc -c < "$file")" -eq "$(wc -c < payload)"
    test "$(cat "$file")" = 'MINIX native archive fixture'
done
cd "$HOME"
rm -r "$work"
trap - 0
test ! -e "$work"
echo ARCHIVEQA_OK
