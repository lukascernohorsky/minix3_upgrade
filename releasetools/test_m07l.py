#!/usr/bin/env python3
"""Compile selected production code against deterministic host fixtures."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
src = (root / "minix/kernel/smp.c").read_text()

apic = (root / 'minix/kernel/arch/i386/apic.c').read_text()
assert 'ICR stuck sending vector' in apic
code = '''
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <setjmp.h>
#define CONFIG_MAX_CPUS 8
typedef uint64_t u64_t;
typedef uintptr_t u32_t;
struct proc { unsigned p_cpu; };
static struct {volatile unsigned flags; u32_t data;} sched_ipi_data[8];
static struct {unsigned val;} big_kernel_lock;
static unsigned now, sent, local, mode;
static unsigned ncpus=8;
static jmp_buf escaped;
#define cpuid 0
#define cpu_is_ready(i) ((i)<8)
#define panic(...) longjmp(escaped, 2)
#define BKL_UNLOCK() do {assert(big_kernel_lock.val); big_kernel_lock.val=0;} while(0)
#define barrier() __sync_synchronize()
static void reset(void) {longjmp(escaped, 1);}
static void read_tsc_64(u64_t *v) {*v=now;}
static u64_t ms_2_cpu_time(unsigned ms) {return ms;}
static void smp_sched_handler(void) {
    assert(big_kernel_lock.val); local++; sched_ipi_data[0].flags=0;
}
static void arch_send_smp_schedule_ipi(unsigned cpu) {
    assert(big_kernel_lock.val && cpu==1 && sched_ipi_data[1].flags==3);
    sent++;
}
static void arch_pause(void) {
    now+=1000;
    if (mode==1) sched_ipi_data[1].flags=0;
    if (mode==2) big_kernel_lock.val=1;
}
''' + src[src.index('static void wait_sched_slot'):src.index('void smp_schedule_stop_proc(')] + '''
enum {APIC_IPI_DEST,APIC_IPI_SELF,APIC_IPI_TO_ALL_BUT_SELF,APIC_IPI_TO_ALL};
enum {APIC_ICR_DEST_FIELD=0,APIC_ICR_DEST_SELF=1<<18,
      APIC_ICR_DEST_ALL_BUT_SELF=3<<18,APIC_ICR_DEST_ALL=2<<18};
#define APIC_ICR_DELIVERY_PENDING 4096
static unsigned reg1, reg2, writes;
static unsigned char cpuid2apicid[8]={0,7};
#define lapic_read_icr1() reg1
#define lapic_read_icr2() reg2
#define lapic_write_icr1(v) do {reg1=(v); writes++;} while(0)
#define lapic_write_icr2(v) do {reg2=(v); writes++;} while(0)
''' + apic[apic.index('void apic_send_ipi(unsigned vector, unsigned cpu, int type)\n{'):apic.index('int apic_send_startup_ipi(unsigned cpu, phys_bytes trampoline)\n{')] + '''
static struct proc p={1};
int main(void) {
    big_kernel_lock.val=1;
    mode=1; sched_ipi_data[1].flags=4; sched_ipi_data[0].flags=1;
    smp_schedule_sync(&p,3);
    assert(sent==1 && local==1 && big_kernel_lock.val==1);
    mode=0;
    if (!setjmp(escaped)) {smp_schedule_sync(&p,3); assert(0);}
    assert(sent==2 && sched_ipi_data[1].flags==3 && p.p_cpu==1);
    assert(sched_ipi_data[1].data==(uintptr_t)&p);
    big_kernel_lock.val=1;
    if (!setjmp(escaped)) {smp_schedule_sync(&p,3); assert(0);}
    assert(sent==2 && sched_ipi_data[1].flags==3);
    mode=2; big_kernel_lock.val=1; sched_ipi_data[0].flags=1;
    if (!setjmp(escaped)) {smp_schedule_sync(&p,3); assert(0);}
    assert(sent==2 && local==2 && p.p_cpu==1);
    mode=0; reg1=APIC_ICR_DELIVERY_PENDING;
    if (!setjmp(escaped)) {apic_send_ipi(241,1,APIC_IPI_DEST); assert(0);}
    assert(!writes);
    reg1=0;
    apic_send_ipi(241,1,APIC_IPI_DEST);
    assert(writes==2 && reg1==241 && reg2==0x07000000);
}
'''

with tempfile.TemporaryDirectory() as tmp:
    exe = Path(tmp) / "probe"
    subprocess.run(["cc", "-std=gnu99", "-Wall", "-Wextra", "-Werror",
                    "-O2", "-x", "c", "-", "-o", str(exe)],
                   input=code, text=True, check=True)
    subprocess.run([str(exe)], timeout=5, check=True)
print("m07l host fixtures passed")
