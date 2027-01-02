#!/bin/sh
# Host contract sanity only. Native execution of the same source is a
# separate required milestone; host success does not qualify MINIX VM.
set -eu
cd "$(dirname "$0")/.."
root=$PWD
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
cd "$work"
for flags in '' '-fsanitize=undefined -fno-sanitize-recover=all'; do
    "${CC:-cc}" -std=gnu99 -Wall -Wextra -Werror -O2 $flags \
        "$root/releasetools/test_amd64_file_mmap.c" -o file-mmap
    ./file-mmap 2> trace.log
    grep -Fxq MMAPQA_STAGE_SHARED_CALL trace.log
    grep -Fxq MMAPQA_STAGE_SHARED_READ trace.log
    test "$(tail -n 1 trace.log)" = MMAPQA_STAGE_CLEANUP
    if grep -Fq MMAPQA_ERRNO_ trace.log; then exit 1; fi
    test -z "$(find . -maxdepth 1 -name '.file-mmap-*' -print)"
done
# A normal, valid mapping request rejected by a simulated unavailable
# platform API must report the call stage (not the first read) and the
# exact numeric errno. No guest or kernel is involved in this host test.
cat > unavailable.c <<'C'
#include <sys/types.h>
#include <sys/mman.h>
#include <errno.h>
#include <stdio.h>
void *qa_mmap(void *address, size_t length, int prot, int flags, int fd, off_t off)
{
    (void)address; (void)length; (void)prot; (void)flags; (void)fd; (void)off;
    errno = ENOTSUP;
    return MAP_FAILED;
}
#ifdef EXPECTED
int main(void) { printf("MMAPQA_ERRNO_%d\n", ENOTSUP); return 0; }
#endif
C
"${CC:-cc}" -std=gnu99 -Wall -Wextra -Werror -O2 -Dmmap=qa_mmap \
    -c "$root/releasetools/test_amd64_file_mmap.c" -o probe.o
"${CC:-cc}" -std=gnu99 -Wall -Wextra -Werror -O2 probe.o unavailable.c -o unavailable
"${CC:-cc}" -std=gnu99 -Wall -Wextra -Werror -O2 -DEXPECTED unavailable.c -o expected
if ./unavailable > unexpected.out 2> unavailable.log; then exit 1
else test "$?" -eq 1; fi
test ! -s unexpected.out
grep -Fxq MMAPQA_STAGE_SHARED_CALL unavailable.log
grep -Fxq "$(./expected)" unavailable.log
if grep -Fxq MMAPQA_STAGE_SHARED_READ unavailable.log; then exit 1; fi
test ! -e .file-mmap-fixture
# Execute the actual installer failure-classifier body on the real
# refused probe output; the rest of the installer needs a MINIX RAM root.
awk '/^    detail=$/{copy=1} copy{print} /^    echo "ARCHIVEQA_FILE_MMAP_EXIT_\$mmap_status"$/{exit}' \
    "$root/releasetools/amd64_transfer/installerqa.sh" > classifier.sh
test -s classifier.sh
cp unavailable.log mmap.log
mmap_status=1 sh classifier.sh > classified.log
grep -Fxq ARCHIVEQA_FILE_MMAP_FAILED_SHARED classified.log
grep -Fxq ARCHIVEQA_FILE_MMAP_STAGE_SHARED_CALL classified.log
grep -Fxq "$(./expected | sed 's/^MMAPQA_/ARCHIVEQA_FILE_MMAP_/')" classified.log
grep -Fxq ARCHIVEQA_FILE_MMAP_EXIT_1 classified.log
# An interrupted read leaves a phase receipt, but no invented errno.
printf '%s\n' MMAPQA_STAGE_SHARED_CALL MMAPQA_STAGE_SHARED_READ > mmap.log
mmap_status=139 sh classifier.sh > classified.log
grep -Fxq ARCHIVEQA_FILE_MMAP_STAGE_SHARED_READ classified.log
grep -Fxq ARCHIVEQA_FILE_MMAP_EXIT_139 classified.log
if grep -Fq ARCHIVEQA_FILE_MMAP_ERRNO_ classified.log; then exit 1; fi
echo 'PASS: ordinary mmap API refusal distinguished from first read (exact errno)'
echo 'PASS: host ordinary file mmap contract sanity (not native MINIX qualification)'
