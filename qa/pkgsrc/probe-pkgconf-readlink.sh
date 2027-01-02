#!/bin/sh
# pkgconf's configure checks only the declaration of readlinkat; the MINIX
# libc header can expose it even when the implemented function is absent.
# Emit the configure cache value only after an ordinary readlink baseline.
set -eu
[ "$#" -eq 0 ] || exit 2
work=$(mktemp -d "${TMPDIR:-/tmp}/pkgconf-api.XXXXXX")
trap 'rm -rf "$work"' 0
trap 'exit 1' 1 2 15
cd "$work"
printf '%s\n' fixture > ordinary-target
ln -s ordinary-target ordinary-link
cat > probe.c <<'C'
#include <fcntl.h>
#include <string.h>
#include <unistd.h>
int main(void)
{
    static const char expected[] = "ordinary-target";
    char buf[64];
    ssize_t len;
#ifdef QA_READLINKAT
    int fd = open(".", O_RDONLY | O_DIRECTORY);
    if (fd < 0)
        return 2;
    len = readlinkat(fd, "ordinary-link", buf, sizeof(buf));
    if (close(fd) != 0)
        return 3;
#else
    len = readlink("ordinary-link", buf, sizeof(buf));
#endif
    return len != (ssize_t)(sizeof(expected)-1) || memcmp(buf, expected, sizeof(expected)-1) != 0;
}
C
# Match the feature macros in the locked upstream configure.ac and require
# an actual declaration, not an implicit-function-declaration acceptance.
compile() {
    cc -D_ATFILE_SOURCE -D_BSD_SOURCE -D_DARWIN_C_SOURCE -D_DEFAULT_SOURCE \
        -D_POSIX_C_SOURCE=200809L -D_XOPEN_SOURCE=700 \
        -Werror=implicit-function-declaration "$@"
}
compile probe.c -o probe >&2
./probe >&2
printf '%s\n' 'PKGCONF_READLINK_BASELINE_OK' >&2
if ! compile -DQA_READLINKAT -c probe.c -o probe-at.o >&2; then
    printf '%s\n' 'PKGCONF_READLINKAT_UNAVAILABLE compile (upstream readlink fallback)' >&2
    printf '%s\n' no
elif ! cc probe-at.o -o probe-at >&2; then
    printf '%s\n' 'PKGCONF_READLINKAT_UNAVAILABLE link (upstream readlink fallback)' >&2
    printf '%s\n' no
elif ! ./probe-at >&2; then
    printf '%s\n' 'PKGCONF_READLINKAT_UNAVAILABLE runtime (upstream readlink fallback)' >&2
    printf '%s\n' no
else
    printf '%s\n' 'PKGCONF_READLINKAT_OK' >&2
    printf '%s\n' yes
fi
