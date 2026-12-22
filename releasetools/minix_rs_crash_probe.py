"""Build an isolated, in-guest RS crash/recovery regression script.

This never signals or restarts an existing system service. RS retains the
public identity of a restarted service, so an endpoint/PID change is not the
success criterion: its SEF restart callback and a fresh request are.
"""
import re
import shlex


# This deliberately self-terminating binary has no device, I/O or IRQ grants.
# sef_exit() invokes SYS_EXIT (a basic call), which generates a self SIGABRT
# in kernel/system/do_exit.c. Unlike service refresh/restart/fi this is an
# unexpected termination. RS then launches a replica with SEF_INIT_RESTART.
SERVICE_SOURCE = r'''#include <minix/drivers.h>
#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static int generation;

static int initialize(int type, sef_init_info_t *info)
{
    (void)info;
    if (type == SEF_INIT_FRESH) generation = 1;
    else if (type == SEF_INIT_RESTART) generation = 2;
    else return EINVAL;
    return OK;
}

/* Close and rename the marker so the shell never sees a partial record. */
static int marker(const char *name)
{
    FILE *f = fopen("marker.tmp", "w");
    if (f == NULL) return -1;
    int n = fprintf(f, "%d %ld\n", generation, (long)getpid());
    if (fclose(f) != 0 || n <= 0) return -1;
    return rename("marker.tmp", name);
}

int main(int argc, char **argv)
{
    if (argc != 2) return 1;
    sef_setcb_init_fresh(initialize);
    sef_setcb_init_restart(initialize);
    sef_startup();
    if (generation == 0 || chdir(argv[1]) != 0) sef_exit(70);
    if (marker(generation == 1 ? "fresh" : "restart") != 0) sef_exit(71);
    for (;;) {
        if (unlink("request") == 0) {
            if (marker("response") != 0) sef_exit(72);
        } else if (abs(errno) != abs(ENOENT)) sef_exit(73);
        if (unlink("crash") == 0) {
            if (generation != 1 || marker("crashed") != 0) sef_exit(74);
            sef_exit(42);
        } else if (abs(errno) != abs(ENOENT)) sef_exit(75);
        sleep(1);
    }
}'''

# Separate ordinary user binary, not linked to libsys: libsys's SEF provides
# a weak _exit alias meant only for privileged system services.
GONE_SOURCE = r'''#include <sys/types.h>
#include <errno.h>
#include <signal.h>
#include <stdlib.h>
int main(int argc, char **argv)
{
    char *end;
    long pid;
    if (argc != 2) return 1;
    errno = 0;
    pid = strtol(argv[1], &end, 10);
    if (errno || *end || pid <= 1 || (long)(pid_t)pid != pid) return 1;
    return (kill((pid_t)pid, 0) == -1 && errno == ESRCH) ? 0 : 1;
}'''

# config parser looks up the binary basename. Basic kernel/VM calls remain,
# and IPC is limited to the services this probe needs. No hardware resources.
SERVICE_CONFIG = "service qarsprobe { uid service; system BASIC; vm BASIC; io NONE; irq NONE; ipc SYSTEM pm vfs rs vm ds; };"


def rs_crash_probe(nonce):
    if not re.fullmatch(r"uefi[0-9a-f]{8}", nonce):
        raise ValueError("unexpected RS probe nonce")
    # The label is unique to this run (RS_MAX_LABEL_LEN = 16 including NUL).
    # Shell is sent over MINIX's canonical tty: no literal newline in probe.
    label = "qars" + nonce[-8:]
    path = "/tmp/" + nonce + "-rs"
    source = "printf '%s\\n' " + " ".join(shlex.quote(line) for line in SERVICE_SOURCE.splitlines())
    gone = "printf '%s\\n' " + " ".join(shlex.quote(line) for line in GONE_SOURCE.splitlines())
    config = "printf '%s\\n' " + shlex.quote(SERVICE_CONFIG)
    return (
        f'set -e; umask 077; d={path}; label={label}; mkdir "$d"; cd "$d"; '
        'managed=no; cleanup() { rc=$?; trap - 0 1 2 15; '
        'if test "$managed" = yes && ! minix-service down "$label"; then '
        'echo "RS probe cleanup failed; leaving files for diagnostics" >&2; exit 1; fi; '
        'cd /; rm -rf "$d" || rc=1; exit "$rc"; }; '
        'trap cleanup 0; trap "exit 1" 1 2 15; '
        f'{source} > qarsprobe.c; {gone} > qarsgone.c; {config} > service.conf; '
        'cc -static -D_MINIX_SYSTEM=1 -fno-builtin qarsprobe.c -lsys -o qarsprobe; '
        'cc -static qarsgone.c -o qarsgone; '
        'mkdir state; chown service state; chmod 755 "$d" qarsprobe; '
        # Never take ownership of an existing label; up is blocking by default.
        'minix-service up "$d/qarsprobe" -label "$label" -config "$d/service.conf" -args "$d/state"; managed=yes; cd state; '
        'await() { tries=30; while ! test -s "$1"; do '
        'test "$tries" -gt 0 || return 1; tries=$((tries-1)); sleep 1 || return 1; done; }; '
        'validpid() { case "$1" in ""|*[!0-9]*) return 1;; esac; test "$1" -gt 1; }; '
        'await fresh; read gen pid < fresh; test "$gen" = 1; validpid "$pid"; kill -0 "$pid"; echo "RS probe fresh: $gen $pid"; '
        ': > request; await response; test "$(cat response)" = "1 $pid"; rm response; '
        ': > crash; await crashed; test "$(cat crashed)" = "1 $pid"; echo "RS probe self-exit: $pid"; '
        'await restart; read gen newpid < restart; test "$gen" = 2; validpid "$newpid"; kill -0 "$newpid"; echo "RS probe restart: $gen $newpid"; '
        'test ! -e crash; : > request; await response; test "$(cat response)" = "2 $newpid"; '
        'minix-service down "$label"; managed=no; '
        'tries=30; while ! "$d/qarsgone" "$newpid"; do '
        'test "$tries" -gt 0; tries=$((tries-1)); sleep 1; done; '
        'echo MINIX_RS_CRASH_RECOVERY_OK')
