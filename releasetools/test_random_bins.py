#!/usr/bin/env python3
"""Verify the actual random driver's ring consumer on partial and full bins."""
from pathlib import Path
import subprocess
import tempfile

root=Path(__file__).resolve().parents[1]
src=(root/"minix/drivers/system/random/main.c").read_text()
start=src.index("#define UPDATE(")
end=src.index("/*===========================================================================*\n *\t\t\t\tr_random",start)
fixture=r'''
#include <assert.h>
#include <stdio.h>
#define RANDOM_SOURCES 16
#define RANDOM_ELEMENTS 64
#define RANDOM_SOURCES_INTERNAL 1
typedef unsigned long rand_t;
struct k_randomness_bin { int r_next, r_size; rand_t r_buf[RANDOM_ELEMENTS]; };
static rand_t seen[128];
static unsigned nseen;
static void random_update(int source, rand_t *r, int n) {
    assert(source==3);
    for(int i=0;i<n;i++) seen[nseen++]=r[i];
}
'''
tests=r'''
int main(void) {
    struct k_randomness_bin b={.r_size=3,.r_next=3};
    for(int i=0;i<64;i++) b.r_buf[i]=1000+i;
    r_updatebin(2,&b);
    assert(nseen==3 && seen[0]==1000 && seen[1]==1001 && seen[2]==1002);
    b.r_size=4; b.r_next=2; nseen=0;
    r_updatebin(2,&b);
    assert(nseen==4 && seen[0]==1062 && seen[1]==1063 && seen[2]==1000 && seen[3]==1001);
    b.r_size=64; b.r_next=0; nseen=0;
    r_updatebin(2,&b);
    assert(nseen==64 && seen[0]==1000 && seen[63]==1063);
    b.r_size=0; nseen=0; r_updatebin(2,&b); assert(!nseen);
    puts("Random: partial, wrapped, full, empty, source isolation: OK");
}
'''
with tempfile.TemporaryDirectory() as tmp:
    c=Path(tmp)/"test.c"; exe=Path(tmp)/"test"
    c.write_text(fixture+src[start:end]+tests)
    subprocess.run(["cc","-Wall","-Wextra","-Werror",str(c),"-o",str(exe)],check=True)
    subprocess.run([str(exe)],check=True)

start=src.index("static void r_random(clock_t UNUSED(stamp))\n{")
end=src.index("/*===========================================================================*\n *\t\t\t\tr_select",start)
periodic=r'''
#include <assert.h>
#include <stdio.h>
#include <stdint.h>
#define UNUSED(x) x __attribute__((unused))
#define OK 0
#define KRANDOM_PERIOD 1
#define RANDOM_SOURCES 16
#define RND_TIMING 0
typedef unsigned long rand_t;
typedef uint32_t u32_t;
typedef long clock_t;
struct k_randomness_bin { int r_size; };
struct k_randomness { struct k_randomness_bin bin[RANDOM_SOURCES]; };
static int seeded, batches, bins, updates, alarm_period, timing, hardware;
static int random_isseeded(void) { return seeded; }
static void random_refresh_entropy(void) { ++hardware; }
static int sys_getrandomness(struct k_randomness *batch) {
    ++batches; batch->bin[0].r_size=3; return OK;
}
static int sys_getrandom_bin(struct k_randomness_bin *bin, int index) {
    assert(index>0); ++bins; bin->r_size=64; return OK;
}
static void r_updatebin(int source, struct k_randomness_bin *bin) {
    (void)source; updates += bin->r_size;
}
static void read_tsc(u32_t *hi,u32_t *lo) { *hi=0; *lo=123; }
static void random_update(int source,rand_t *x,int n) {
    assert(source==RND_TIMING && *x==123 && n==1); ++timing;
}
static int sys_setalarm(int period,int abs) {
    assert(!abs); alarm_period=period; return OK;
}
'''
periodic_tests=r'''
int main(void) {
    r_random(0);
    assert(batches==1 && bins==0 && updates==3 && timing==1 && hardware==1 && alarm_period==1);
    seeded=1; r_random(0);
    assert(batches==1 && bins==1 && updates==67 && timing==2 && hardware==2 && alarm_period==500);
    puts("Random: fast unseeded partial collection, seeded periodic collection: OK");
}
'''
with tempfile.TemporaryDirectory() as tmp:
    c=Path(tmp)/"collect.c"; exe=Path(tmp)/"collect"
    c.write_text(periodic+src[start:end]+periodic_tests)
    subprocess.run(["cc","-Wall","-Wextra","-Werror",str(c),"-o",str(exe)],check=True)
    subprocess.run([str(exe)],check=True)
