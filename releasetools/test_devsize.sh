#!/bin/sh
set -eu
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/machine" "$work/minix"
: > "$work/machine/partition.h"
cat > "$work/minix/partition.h" <<'H'
#include <stdint.h>
struct part_geom { uint64_t base,size; };
#define DIOCGETP 12345
H
cat > "$work/mock.c" <<'C'
#include <stdarg.h>
#include <stdlib.h>
#include <stdint.h>
#include <minix/partition.h>
int test_open(const char *p,int flags,...) { (void)p;(void)flags;return 7; }
int test_close(int fd) { (void)fd;return 0; }
int test_ioctl(int fd,unsigned long request,...)
{
    va_list ap;struct part_geom *p;
    if(fd!=7 || request!=DIOCGETP) return -1;
    va_start(ap,request);p=va_arg(ap,struct part_geom *);va_end(ap);
    p->base=0;p->size=strtoull(getenv("DISK_BYTES"),NULL,10);return 0;
}
C
cc -std=c99 -Wall -Wextra -Werror -I"$work" -Dopen=test_open -Dclose=test_close \
    -Dioctl=test_ioctl minix/commands/devsize/devsize.c "$work/mock.c" -o "$work/devsize"
test "$(DISK_BYTES=512 "$work/devsize" dummy)" = 1
test "$(DISK_BYTES=2199023255552 "$work/devsize" dummy)" = 4294967296
test "$(DISK_BYTES=3298534883328 "$work/devsize" dummy)" = 6442450944
echo 'devsize 64-bit sector fixtures passed'
