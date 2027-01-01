#!/bin/sh
# Exercise the exact VFS last_dir pathname splitting fragment on ordinary
# names. The host fixture does not exercise permissions or actual guest IO.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
awk '/cp = strrchr\(resolve->l_path, .\/.\);/ {p=1;n++} p && /\/\* Resolve up to and including the last directory/ {p=0} p {print} END{if(n!=1)exit 1}' "$root/minix/servers/vfs/path.c" > "$work/split.h"
cat > "$work/test.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <limits.h>
#include <stdio.h>
#include <string.h>
static size_t host_strlcpy(char *dst,const char *src,size_t cap)
{
    size_t n=strlen(src);if(cap){size_t k=n<cap-1?n:cap-1;memcpy(dst,src,k);dst[k]=0;}return n;
}
#define strlcpy host_strlcpy
struct lookup {char *l_path;};
static int split(char *path,char *entry)
{
    char *cp,dir_entry[NAME_MAX+1];int err_code=0;void *res_vp=path;
    struct lookup obj={path},*resolve=&obj;
    do {
#include "split.h"
        strcpy(entry,dir_entry);return 0;
    } while(0);
    assert(!res_vp);return err_code;
}
static void check(const char *input,const char *dir,const char *name)
{
    char path[PATH_MAX],entry[NAME_MAX+1];
    assert(strlen(input)<sizeof(path));strcpy(path,input);
    assert(split(path,entry)==0);assert(!strcmp(path,dir));assert(!strcmp(entry,name));
}
int main(void)
{
    check("payload",".","payload");check("dir/payload","dir","payload");
    check("./payload",".","payload");check("dir//payload","dir","payload");
    check("/payload","/","payload");check("dir/","dir",".");check("/","/",".");
    char path[NAME_MAX+2],entry[NAME_MAX+1];memset(path,'x',sizeof(path)-1);path[sizeof(path)-1]=0;
    assert(split(path,entry)==ENAMETOOLONG);
    puts("PASS: actual VFS final component split, ordinary bare/relative/absolute paths and name bound");return 0;
}
C
case ${VFS_PATH_SANITIZE:-0} in
 0) set --;; 1) set -- -fsanitize=undefined -fno-sanitize-recover=all;;
 2) set -- -fsanitize=address,undefined,pointer-compare -fno-sanitize-recover=all;; *) exit 2;;
esac
"${CC:-cc}" -std=gnu99 -O1 -g -Wall -Wextra -Werror "$@" "$work/test.c" -o "$work/test"
if [ "${VFS_PATH_SANITIZE:-0}" = 2 ]; then
    ASAN_OPTIONS=detect_invalid_pointer_pairs=2:halt_on_error=1:detect_leaks=1 "$work/test"
else
    "$work/test"
fi
