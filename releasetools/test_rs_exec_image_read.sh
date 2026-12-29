#!/bin/sh
# Exercise the exact RS image reader with inert local files and I/O
# fixtures. Never execute the input, launch services or touch host policy.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' 0
trap 'exit 1' HUP INT TERM
cat > "$tmp/test.c" <<'C'
#define _POSIX_C_SOURCE 200809L
#include <sys/types.h>
#include <sys/stat.h>
#include <assert.h>
#include <elf.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
typedef Elf64_Ehdr Elf_Ehdr;
struct rprocpub { const char *label; };
struct rproc { char *r_exec; size_t r_exec_len; char *r_argv[1]; struct rprocpub *r_pub; };
static int rs_verbose;
enum { HOST_EINTR=EINTR, HOST_EIO=EIO, HOST_ENOENT=ENOENT, HOST_ENOMEM=ENOMEM,
    HOST_EBUSY=EBUSY, HOST_ENOEXEC=ENOEXEC, HOST_EFBIG=EFBIG };
/* The MINIX system-server ABI returns negative error constants. libc
 * errno remains positive, exactly as with the real MINIX interface. */
#undef EINTR
#undef EIO
#undef ENOMEM
#undef EBUSY
#undef ENOEXEC
#undef EFBIG
#define EINTR (-HOST_EINTR)
#define EIO (-HOST_EIO)
#define ENOMEM (-HOST_ENOMEM)
#define EBUSY (-HOST_EBUSY)
#define ENOEXEC (-HOST_ENOEXEC)
#define EFBIG (-HOST_EFBIG)
#define OK 0
static int nopen,nclose,nstat,nread,failstat,failread,interrupt_at,eof_at,changed,
    badsize,failmalloc,failclose,allocs;
static size_t maxread;
static int fixture_open(const char *p, int flags)
{
    assert(flags == (O_RDONLY|O_NONBLOCK)); ++nopen; return open(p,flags);
}
static int fixture_fstat(int fd, struct stat *sb)
{
    ++nstat;
    if (nstat==failstat) { errno=HOST_EIO; return -1; }
    int r=fstat(fd,sb);
    if (!r && badsize) sb->st_size=-1;
    if (!r && changed && nstat==2) ++sb->st_size;
    return r;
}
static ssize_t fixture_read(int fd, void *b, size_t count)
{
    ++nread;
    if (nread==interrupt_at) { errno=HOST_EINTR; return -1; }
    if (nread==failread) { errno=HOST_EIO; return -1; }
    if (nread==eof_at) return 0;
    if (maxread && count>maxread) count=maxread;
    return read(fd,b,count);
}
static int fixture_close(int fd)
{
    ++nclose;
    int r=close(fd);
    if (failclose) { errno=HOST_EIO; return -1; }
    return r;
}
static void *fixture_malloc(size_t n)
{
    if (failmalloc) return NULL;
    void *p=malloc(n);
    if (p) ++allocs;
    return p;
}
static void fixture_free(void *p)
{
    if (p) --allocs;
    free(p);
}
#define open fixture_open
#define fstat fixture_fstat
#define read fixture_read
#define close fixture_close
#define malloc fixture_malloc
#define free fixture_free
C
awk '$0=="int read_exec(rp)" {active=1; found++}
active {print}
active && $0=="}" {active=0; done++}
END {if(found!=1 || done!=1 || active) exit 1}' "$root/minix/servers/rs/manager.c" >> "$tmp/test.c"
cat >> "$tmp/test.c" <<'C'
#undef open
#undef fstat
#undef read
#undef close
#undef malloc
#undef free
static void reset(void)
{
    assert(allocs==0);
    nopen=nclose=nstat=nread=failstat=failread=interrupt_at=eof_at=changed=
        badsize=failmalloc=failclose=0;
    maxread=0;
}
static void check_empty(struct rproc *rp, int expected)
{
    assert(read_exec(rp)==expected);
    assert(rp->r_exec==NULL && rp->r_exec_len==0 && allocs==0);
}
int main(int argc, char **argv)
{
    assert(argc==5);
    char bytes[513];
    for (size_t i=0;i<sizeof bytes;++i) bytes[i]=(char)(i%127);
    int fd=open(argv[1],O_WRONLY|O_CREAT|O_TRUNC,0600);
    assert(fd>=0 && write(fd,bytes,sizeof bytes)==sizeof bytes && close(fd)==0);
    fd=open(argv[2],O_WRONLY|O_CREAT|O_TRUNC,0600);
    assert(fd>=0 && write(fd,bytes,1)==1 && close(fd)==0);
    struct rprocpub pub={"fixture"};
    struct rproc rp={.r_argv={argv[1]},.r_pub=&pub};

    reset(); maxread=7; interrupt_at=2;
    assert(read_exec(&rp)==0 && nread>70 && nstat==2 && nclose==1 &&
        rp.r_exec_len==sizeof bytes && allocs==1);
    assert(!memcmp(rp.r_exec,bytes,sizeof bytes));
    assert(read_exec(&rp)==EBUSY && nopen==1);
    fixture_free(rp.r_exec); rp.r_exec=NULL; rp.r_exec_len=0;

    reset(); failstat=1; check_empty(&rp,EIO); assert(nclose==1);
    reset(); failstat=2; check_empty(&rp,EIO); assert(nclose==1);
    reset(); failread=1; check_empty(&rp,EIO); assert(nclose==1);
    reset(); maxread=17; failread=2; check_empty(&rp,EIO); assert(nclose==1);
    reset(); eof_at=1; check_empty(&rp,EIO); assert(nclose==1);
    reset(); maxread=17; eof_at=2; check_empty(&rp,EIO); assert(nclose==1);
    reset(); changed=1; check_empty(&rp,EIO); assert(nclose==1);
    reset(); failclose=1; check_empty(&rp,EIO); assert(nclose==1);
    reset(); failmalloc=1; check_empty(&rp,ENOMEM); assert(nclose==1 && nread==0);
    reset(); badsize=1; check_empty(&rp,ENOEXEC); assert(nclose==1 && !nread);
    reset(); rp.r_argv[0]=argv[2]; check_empty(&rp,ENOEXEC);
    assert(nclose==1 && !nread);
    reset(); rp.r_argv[0]=argv[3]; check_empty(&rp,ENOEXEC);
    assert(nclose==1 && !nread);
    reset(); rp.r_argv[0]=argv[4];
    check_empty(&rp,-HOST_ENOENT); assert(nclose==0);
    puts("PASS: RS complete image, short reads, EINTR, existing image, 13 failure/cleanup cases");
    return 0;
}
C
"${CC:-cc}" -std=c17 -Wall -Wextra -Werror ${RS_IMAGE_TEST_CFLAGS:-} "$tmp/test.c" -o "$tmp/test"
"$tmp/test" "$tmp/image" "$tmp/short" "$tmp" "$tmp/missing"
