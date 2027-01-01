#!/bin/sh
# Private disposable bootqa home on the qualification-only RAM filesystem.
# Neither an installer nor a storage device test.
set -eu
work=
reason=HOME
cleanup() {
    rc=$?
    trap - 0
    if [ -n "$work" ]; then cd "$HOME" && rm -r "$work" || rc=1; fi
    if [ "$rc" -ne 0 ]; then
        echo "ARCHIVEQA_CAUSE_$reason"
        echo ARCHIVEQA_FAILED
    fi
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
reason=CWD
[ "$(pwd -P)" = "$HOME/$work" ]
TMPDIR=$HOME/$work; export TMPDIR
# Use the already verified ordinary echo path to construct the archive
# fixture, without conflating archive qualification with printf output.
reason=PAYLOAD_CREATE
echo 'MINIX native archive fixture' > payload
reason=PAYLOAD_SIZE
[ "$(wc -c < payload)" -eq 29 ]
reason=PAYLOAD_READ
IFS= read -r value < payload
[ "$value" = 'MINIX native archive fixture' ]
echo ARCHIVEQA_PAYLOAD_OK
# Keep arbitrary child output in the private disposable directory. Map only
# known, fixed failure categories to receipts; never print the raw log.
reason=PAX_OTHER
if /archiveqa/pax -w -O -x ustar -b 1024 -f fixture.tar payload > pax.log 2>&1; then
    :
else
    rc=$?
    case "$rc" in
        126|127) reason=PAX_EXEC;;
        *) if [ "$rc" -ge 128 ]; then reason=PAX_SIGNAL_EXIT; fi;;
    esac
    if [ "$reason" = PAX_OTHER ]; then
        while IFS= read -r line; do
            case "$line" in
                *'Cannot get working directory'*) reason=PAX_CWD; break;;
                *'Unable to set up signal'*) reason=PAX_SIGNAL; break;;
                *'Cannot allocate memory'*) reason=PAX_MEMORY; break;;
                *'Failed open'*|*"Can't open current working directory"*) reason=PAX_OPEN; break;;
                *'Failed stat'*|*'Unable to access'*) reason=PAX_STAT; break;;
                *'Failed write'*|*'partial archive write'*) reason=PAX_WRITE; break;;
                *'usage:'*|*'Invalid block size'*) reason=PAX_USAGE; break;;
            esac
        done < pax.log
    fi
    exit 1
fi
echo ARCHIVEQA_TAR_OK
reason=GZIP
/archiveqa/gzip -c fixture.tar > fixture.tgz
/archiveqa/gzip -t fixture.tgz
/archiveqa/gzip -dc fixture.tgz > decoded.tar
echo ARCHIVEQA_GZIP_OK
# Both decoded TAR and the native pax gzip pipe must restore the exact
# ordinary one-line payload. Check bytes as well as command substitution
# to catch missing or extra trailing newline(s).
reason=PLAIN
mkdir plain out
(cd plain && /archiveqa/pax -Or -f ../decoded.tar)
echo ARCHIVEQA_PLAIN_OK
reason=PAX_Z
(cd out && /archiveqa/pax -Orz -f ../fixture.tgz)
echo ARCHIVEQA_PAX_Z_OK
reason=COMPARE
for file in plain/payload out/payload; do
    test "$(wc -c < "$file")" -eq "$(wc -c < payload)"
    test "$(cat "$file")" = 'MINIX native archive fixture'
done
echo ARCHIVEQA_COMPARE_OK
# Keep the original formatted payload requirement as a separate mandatory
# check after the archivers. A successful archive never excuses printf.
reason=PRINTF_WRITE
printf '%s\n' 'MINIX native archive fixture' > formatted
reason=PRINTF_SIZE
[ "$(wc -c < formatted)" -eq 29 ]
reason=PRINTF_READ
[ "$(cat formatted)" = 'MINIX native archive fixture' ]
echo ARCHIVEQA_PRINTF_OK
reason=CLEANUP
cd "$HOME"
rm -r "$work"
test ! -e "$work"
work=
trap - 0
echo ARCHIVEQA_OK
