/* SPDX-License-Identifier: BSD-2-Clause
 * Host-only ordinary device-inventory fixture of actual printroot -r.
 * No host devices are read or created; filesystem probing is forbidden.
 */
#include <sys/types.h>
#include <sys/stat.h>
#ifdef __linux__
#include <sys/sysmacros.h>
#endif
#include <dirent.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>

static int stream;
static unsigned pos;
static const char *scenario(void) { return getenv("PRINTROOT_CASE"); }

static int
fixture_stat(const char *path, struct stat *st)
{
    memset(st, 0, sizeof(*st));
    if (strcmp(path, "/")==0) {
        if (strcmp(scenario(), "root-error")==0) { errno=ENOENT; return -1; }
        st->st_mode=S_IFDIR|0755;
        st->st_dev=makedev(1,6);
        return 0;
    }
    if (strcmp(path, "/dev/char-match")==0) {
        st->st_mode=S_IFCHR|0600;
        st->st_rdev=makedev(1,6);
        return 0;
    }
    if (strcmp(path, "/dev/other")==0) {
        st->st_mode=S_IFBLK|0600;
        st->st_rdev=makedev(1,5);
        return 0;
    }
    if (strcmp(path, "/dev/imgrd")==0 && strcmp(scenario(), "match")==0) {
        st->st_mode=S_IFBLK|0600;
        st->st_rdev=makedev(1,6);
        return 0;
    }
    errno=ENOENT;
    return -1;
}

static DIR *
fixture_opendir(const char *path)
{
    if (strcmp(path, "/dev/")!=0 || strcmp(scenario(), "dir-error")==0) {
        errno=ENOENT;
        return NULL;
    }
    pos=0;
    return (DIR *)(void *)&stream;
}

static struct dirent *
fixture_readdir(DIR *dp)
{
    static const char *const names[]={"char-match","missing","other","imgrd"};
    static struct dirent entry;
    if (dp!=(DIR *)(void *)&stream) abort();
    if (pos>=sizeof names/sizeof names[0]) return NULL;
    memset(&entry,0,sizeof entry);
    strcpy(entry.d_name,names[pos++]);
    return &entry;
}

int fsversion(char *device, char *program);
int
fsversion(char *device, char *program)
{
    (void)device; (void)program;
    /* -r must not probe or read any raw block device. */
    abort();
}

#define stat(path, buf) fixture_stat(path, buf)
#define opendir(path) fixture_opendir(path)
#define readdir(dir) fixture_readdir(dir)
#include "printroot.c"
