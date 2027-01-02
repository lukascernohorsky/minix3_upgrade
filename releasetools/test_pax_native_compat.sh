#!/bin/sh
# Validate ordinary pax inherited signal dispositions and exact ustar fields.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
awk '/^install_cleanup_handler\(/ { print "static int"; active=1 } active { print } active && /^}/ { exit }' bin/pax/pax.c > "$work/helper.inc"
grep -q '^install_cleanup_handler(' "$work/helper.inc"
# Extract the exact production write of the two-byte, non-NUL ustar field.
awk '/memcpy\(hd->version, TVERSION, TVERSLEN\)/ {print; n++} END{exit n!=1}' bin/pax/tar.c > "$work/version.inc"
awk '/^#define[[:space:]]+(TVERSION|TVERSLEN)[[:space:]]/ {print; n++} END{exit n!=2}' bin/pax/tar.h > "$work/tar-version.inc"
cat > "$work/test.c" <<'C'
#define _POSIX_C_SOURCE 200809L
#include <assert.h>
#include <errno.h>
#include <signal.h>
#include <string.h>
#include <stdio.h>
#include "helper.inc"

static volatile sig_atomic_t caught;
static void record(int signo) { caught = signo; }
int main(void)
{
    const int signs[] = {SIGHUP, SIGTERM, SIGINT, SIGQUIT
#ifdef SIGXCPU
        , SIGXCPU
#endif
    };
    struct sigaction action = {0}, old = {0}, set = {0};
    action.sa_handler = record;
    assert(sigemptyset(&action.sa_mask) == 0);
    assert(sigaddset(&action.sa_mask, SIGPIPE) == 0);
    assert(sigemptyset(&set.sa_mask) == 0);
    for (size_t i = 0; i < sizeof signs / sizeof signs[0]; ++i) {
        struct sigaction original;
        assert(sigaction(signs[i], NULL, &original) == 0);
        set.sa_handler = SIG_IGN;
        assert(sigaction(signs[i], &set, NULL) == 0);
        assert(install_cleanup_handler(signs[i], &action) == 0);
        assert(sigaction(signs[i], NULL, &old) == 0 && old.sa_handler == SIG_IGN);
        set.sa_handler = SIG_DFL;
        assert(sigaction(signs[i], &set, NULL) == 0);
        assert(install_cleanup_handler(signs[i], &action) == 0);
        assert(sigaction(signs[i], NULL, &old) == 0 && old.sa_handler == record);
        assert(sigismember(&old.sa_mask, SIGPIPE) == 1);
        caught = 0;
        assert(raise(signs[i]) == 0 && caught == signs[i]);
        assert(sigaction(signs[i], &original, NULL) == 0);
    }
    errno = 0;
    assert(install_cleanup_handler(-1, &action) == -1 && errno == EINVAL);
    /* The write is exactly two archive bytes, with no trailing NUL. */
#include "tar-version.inc"
    struct archive_field { char before; char version[TVERSLEN]; char after; } field = {'a', {'x','y'}, 'z'};
    struct archive_field *hd = &field;
#include "version.inc"
    assert(field.before == 'a' && field.after == 'z' && memcmp(field.version, "00", 2) == 0);
    puts("PASS: actual pax ignored/default dispositions, signal mask, query refusal and exact ustar field");
    return 0;
}
C
case ${PAX_COMPAT_UBSAN:-0} in
 0) san=;; 1) san='-fsanitize=undefined -fno-sanitize-recover=all';; *) exit 2;;
esac
"${CC:-cc}" -std=gnu99 -Wall -Wextra -Werror $san "$work/test.c" -o "$work/test"
"$work/test"
