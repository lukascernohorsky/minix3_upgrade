#!/usr/bin/env python3
"""Exercise the actual MINIX file action implementation on the host.

Native process creation is not used. All directory and descriptor operations
are confined to a temporary directory.
"""
import os
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
header = (ROOT / "sys/sys/spawn.h").read_text()
types = header[header.index("enum fae_action"):header.index("typedef struct posix_spawnattr")]
types += "typedef struct posix_spawn_file_actions posix_spawn_file_actions_t;\n"
source = (ROOT / "lib/libc/gen/posix_spawn_fileactions.c").read_text()
builders = source[source.index("#define MIN_SIZE"):]
source = (ROOT / "minix/lib/libc/sys/posix_spawn.c").read_text()
actions = source[source.index("static int\nmove_fd_up"):source.index("int\nposix_spawn(")]
shim = """
#define _POSIX_C_SOURCE 200809L
#include <assert.h>
#include <errno.h>
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
static unsigned freed;
static int interrupt_read, interrupt_write;
static ssize_t test_read(int fd, void *buf, size_t count)
{
    if (interrupt_read) {
        interrupt_read = 0;
        errno = EINTR;
        return -1;
    }
    /* Force fragmented delivery, regardless of the host's pipe behavior. */
    return read(fd, buf, count > 1 ? 1 : count);
}
static ssize_t test_write(int fd, const void *buf, size_t count)
{
    if (interrupt_write) {
        interrupt_write = 0;
        errno = EINTR;
        return -1;
    }
    return write(fd, buf, count);
}

static void tracked_free(void *p)
{
    ++freed;
    free(p);
}
"""
probe = """
static void assert_directory(int fd)
{
    struct stat expected, actual;
    assert(fstat(fd, &expected) == 0);
    assert(stat(".", &actual) == 0);
    assert(expected.st_dev == actual.st_dev && expected.st_ino == actual.st_ino);
}
int main(void)
{
    posix_spawn_file_actions_t fa;
    int p[2], root, nested, regular, original, status;
    posix_spawn_file_actions_entry_t entry = {0};
    assert(mkdir("a", 0700) == 0 && mkdir("a/b", 0700) == 0);
    root = open(".", O_RDONLY);
    nested = open("a/b", O_RDONLY);
    regular = open("file", O_CREAT | O_RDWR, 0600);
    assert(root >= 0 && nested >= 0 && regular >= 0);
    assert(pipe(p) == 0);
    status = p[1];
    assert(fcntl(status, F_SETFD, FD_CLOEXEC) == 0);
    assert(posix_spawn_file_actions_init(&fa) == 0);
    assert(posix_spawn_file_actions_addchdir(&fa, "a") == 0);
    assert(posix_spawn_file_actions_addchdir(&fa, "b") == 0);
    assert(process_file_actions(&fa, &status) == 0);
    assert_directory(nested);
    assert(posix_spawn_file_actions_destroy(&fa) == 0);
    assert(freed == 3); /* two copied paths and array */

    assert(posix_spawn_file_actions_init(&fa) == 0);
    assert(posix_spawn_file_actions_addfchdir(&fa, root) == 0);
    assert(posix_spawn_file_actions_addopen(&fa, regular, "file", O_RDONLY, 0) == 0);
    assert(process_file_actions(&fa, &status) == 0);
    assert_directory(root);
    assert(posix_spawn_file_actions_destroy(&fa) == 0);
    assert(freed == 5); /* open path and array, no fchdir allocation */

    entry.fae_action = FAE_CHDIR;
    entry.fae_chdir_path = "absent";
    assert(process_file_actions_entry(&entry, &status) == ENOENT);
    entry.fae_action = FAE_FCHDIR;
    entry.fae_fildes = regular;
    assert(process_file_actions_entry(&entry, &status) == ENOTDIR);
    entry.fae_fildes = status;
    assert(process_file_actions_entry(&entry, &status) == EBADF);
    entry.fae_fildes = -1;
    assert(process_file_actions_entry(&entry, &status) == EBADF);
    entry.fae_action = (enum fae_action) 99;
    assert(process_file_actions_entry(&entry, &status) == EINVAL);

    original = status;
    entry.fae_action = FAE_DUP2;
    entry.fae_fildes = root;
    entry.fae_newfildes = original;
    assert(process_file_actions_entry(&entry, &status) == 0);
    assert(status > original && (fcntl(status, F_GETFD) & FD_CLOEXEC));
    assert(fcntl(original, F_GETFD) == 0);
    assert(fchdir(original) == 0);
    assert_directory(root);
    assert(write(status, "x", 1) == 1);
    char byte;
    assert(read(p[0], &byte, 1) == 1 && byte == 'x');
    close(original);
    close(status);
    close(p[0]);
    close(root);
    close(nested);
    close(regular);

    assert(pipe(p) == 0);
    interrupt_read = interrupt_write = 1;
    write_spawn_status(p[1], ENOENT);
    close(p[1]);
    assert(read_spawn_status(p[0]) == ENOENT);
    close(p[0]);

    assert(pipe(p) == 0);
    close(p[1]);
    assert(read_spawn_status(p[0]) == 0);
    close(p[0]);

    assert(pipe(p) == 0);
    assert(write(p[1], "x", 1) == 1);
    close(p[1]);
    assert(read_spawn_status(p[0]) == EIO);
    close(p[0]);
    return 0;
}
"""
with tempfile.TemporaryDirectory() as tmp:
    tmp = Path(tmp)
    path = tmp / "probe.c"
    path.write_text(shim + types + "\n#define free tracked_free\n" +
                    builders + "\n#undef free\n#define read test_read\n"
                    "#define write test_write\n" + actions +
                    "\n#undef read\n#undef write\n" + probe)
    subprocess.run(
        [os.environ.get("CC", "cc"), "-std=c99", "-Wall", "-Wextra", "-Werror",
         "-fsanitize=undefined", "-fno-sanitize-recover=all", str(path),
         "-o", str(tmp / "probe")], check=True,
    )
    subprocess.run([str(tmp / "probe")], cwd=tmp, check=True, timeout=10)

print("spawn action order, errno, path ownership and status FD_CLOEXEC and EINTR/framing OK")
