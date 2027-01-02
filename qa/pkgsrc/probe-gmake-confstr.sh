#!/bin/sh
# GNU make 4.4.1's posix_spawn branch also uses confstr(_CS_PATH), which
# its configure does not check. Measure it, and require an ordinary working
# fork/exec baseline before emitting any optional feature result.
set -eu
[ "$#" -eq 0 ] || exit 2
work=$(mktemp -d "${TMPDIR:-/tmp}/gmake-confstr.XXXXXX")
trap 'rm -rf "$work"' 0
trap 'exit 1' 1 2 15
cd "$work"
cat > baseline.c <<'C'
#define _POSIX_C_SOURCE 200809L
#define _NETBSD_SOURCE 1
#define _GNU_SOURCE 1
#include <errno.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>
int main(void)
{
    int status;
    pid_t pid = fork(), waited;
    if (pid < 0)
        return 2;
    if (pid == 0) {
        execl("/bin/sh", "sh", "-c", "exit 0", (char *)0);
        _exit(127);
    }
    do {
        waited = waitpid(pid, &status, 0);
    } while (waited < 0 && errno == EINTR);
    return waited != pid || !WIFEXITED(status) || WEXITSTATUS(status) != 0;
}
C
cat > confstr.c <<'C'
#define _POSIX_C_SOURCE 200809L
#define _NETBSD_SOURCE 1
#define _GNU_SOURCE 1
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
int main(void)
{
    size_t n = confstr(_CS_PATH, NULL, 0), got;
    char *buf;
    int ok;
    if (n <= 1)
        return 2;
    buf = malloc(n);
    if (buf == NULL)
        return 3;
    memset(buf, 0x7f, n);
    got = confstr(_CS_PATH, buf, n);
    ok = got == n && buf[0] != '\0' && buf[n-1] == '\0';
    free(buf);
    return ok ? 0 : 4;
}
C
# Require POSIX declarations with the common GNU/NetBSD extension namespace
# enabled by upstream configure. Every symbol must actually link, not merely
# be accepted as an implicit C declaration by the legacy compiler.
cc -Werror=implicit-function-declaration baseline.c -o baseline >&2
./baseline >&2
printf '%s\n' 'GMAKE_FORK_EXEC_BASELINE_OK' >&2
if ! cc -Werror=implicit-function-declaration -c confstr.c -o probe-confstr.o >&2; then
    printf '%s\n' 'GMAKE_CONFSTR_UNAVAILABLE compile (upstream fork/exec fallback)' >&2
    printf '%s\n' no
elif ! cc probe-confstr.o -o probe-confstr >&2; then
    printf '%s\n' 'GMAKE_CONFSTR_UNAVAILABLE link (upstream fork/exec fallback)' >&2
    printf '%s\n' no
elif ! ./probe-confstr >&2; then
    printf '%s\n' 'GMAKE_CONFSTR_UNAVAILABLE runtime (upstream fork/exec fallback)' >&2
    printf '%s\n' no
else
    printf '%s\n' 'GMAKE_CONFSTR_OK' >&2
    printf '%s\n' yes
fi
