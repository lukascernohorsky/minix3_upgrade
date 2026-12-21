#include <assert.h>

#include "smp.h"
#include "interrupt.h"
#include "clock.h"
#include <minix/u64.h>

unsigned ncpus;
unsigned ht_per_core;
unsigned bsp_cpu_id;

struct cpu cpus[CONFIG_MAX_CPUS];

/* info passed to another cpu along with a sched ipi */
struct sched_ipi_data {
	volatile u32_t	flags;
	volatile u32_t	data;
};

static struct sched_ipi_data  sched_ipi_data[CONFIG_MAX_CPUS];

#define SCHED_IPI_STOP_PROC	1
#define SCHED_IPI_VM_INHIBIT	2
#define SCHED_IPI_SAVE_CTX	4

static volatile unsigned ap_cpus_booted;

SPINLOCK_DEFINE(big_kernel_lock)
SPINLOCK_DEFINE(boot_lock)

/* Timer interrupts may be unavailable while VM switches mappings.
 * Use the calibrated TSC and an independent ceiling for a stalled TSC. */
static u64_t boot_cycles(void)
{
	u64_t now;

	read_tsc_64(&now);
	return now;
}

static void wait_for_boot_lock(unsigned expected)
{
	u64_t start = boot_cycles();
	u64_t budget = ms_2_cpu_time(10000);
	unsigned polls = 200000000U;

	for (;;) {
		if (ap_cpus_booted == expected) {
#if CONFIG_MAX_CPUS > 1
			/* Same zero-to-one exchange as arch_spinlock_lock. Do not
			 * block indefinitely on an AP that never left the kernel. */
			if (!__sync_lock_test_and_set(&big_kernel_lock.val, 1)) {
				barrier();
				return;
			}
#else
			return;
#endif
		}
		if (!--polls || (budget && boot_cycles() - start >= budget)) {
			/* An AP could own the BKL. Never continue or enter the
			 * ordinary panic shutdown path as if we held it. */
			printf("SMP: boot timeout, %u of %u APs finished\n",
			    ap_cpus_booted, expected);
			reset();
		}
		arch_pause();
	}
}

void wait_for_APs_to_finish_booting(void)
{
	unsigned n = 0;
	int i;

	/* check how many cpus are actually alive */
	for (i = 0 ; i < ncpus ; i++) {
		if (cpu_test_flag(i, CPU_IS_READY | CPU_HAS_ENTERED))
			n++;
	}
	if (n != ncpus)
		printf("WARNING only %d out of %d cpus booted\n", n, ncpus);

	if (!n)
		panic("SMP: no bootstrap CPU");
	if (n == 1)
		return;

	/* Let APs acquire the kernel lock to finish initialization. */
	BKL_UNLOCK();
	wait_for_boot_lock(n - 1);
}

void ap_boot_finished(unsigned cpu)
{
	/* Called with the BKL after LAPIC, FPU, timer and idle setup. */
	assert(cpu < ncpus && cpu_test_flag(cpu, CPU_HAS_ENTERED));
	assert(!cpu_is_ready(cpu));
	cpu_clear_flag(cpu, CPU_HAS_ENTERED);
	cpu_set_flag(cpu, CPU_IS_READY);
	barrier();
	ap_cpus_booted++;
}

void smp_ipi_halt_handler(void)
{
	ipi_ack();
	stop_local_timer();
	arch_smp_halt_cpu();
}

void smp_schedule(unsigned cpu)
{
	arch_send_smp_schedule_ipi(cpu);
}

void smp_sched_handler(void);

/* The caller owns the BKL on entry and return. A timeout is fatal:
 * the remote CPU may still be saving the FPU state through the published
 * pointer. Never reclaim that slot or resume migration on a timeout. */
static void wait_sched_slot(unsigned cpu, unsigned mycpu)
{
	u64_t start, now, budget = ms_2_cpu_time(10000);
	unsigned polls = 200000000U;

	read_tsc_64(&start);
	BKL_UNLOCK();
	for (;;) {
		if (!sched_ipi_data[cpu].flags || sched_ipi_data[mycpu].flags) {
			/* Recheck under the lock. A competing sender may have
			 * acquired the slot while we were waiting for the BKL. */
#if CONFIG_MAX_CPUS > 1
			if (!__sync_lock_test_and_set(&big_kernel_lock.val, 1))
#endif
			{
				barrier();
				if (sched_ipi_data[mycpu].flags)
					smp_sched_handler();
				if (!sched_ipi_data[cpu].flags)
					return;
				BKL_UNLOCK();
			}
		}
		read_tsc_64(&now);
		if (!--polls || (budget && now - start >= budget)) {
			printf("SMP: CPU %u timed out waiting for CPU %u, flags %x\n",
			    mycpu, cpu, sched_ipi_data[cpu].flags);
			reset();
		}
		arch_pause();
	}
}

static void smp_schedule_sync(struct proc *p, unsigned task)
{
	unsigned cpu = p->p_cpu;
	unsigned mycpu = cpuid;

	assert(cpu != mycpu);
	if (cpu >= ncpus || !cpu_is_ready(cpu))
		panic("SMP: invalid synchronous IPI target %u", cpu);

	if (sched_ipi_data[cpu].flags)
		wait_sched_slot(cpu, mycpu);
	if (p->p_cpu != cpu || !cpu_is_ready(cpu))
		panic("SMP: CPU ownership changed before IPI to %u", cpu);

	sched_ipi_data[cpu].data = (u32_t)p;
	barrier();
	sched_ipi_data[cpu].flags = task;
	barrier();
	arch_send_smp_schedule_ipi(cpu);
	wait_sched_slot(cpu, mycpu);
	if (p->p_cpu != cpu)
		panic("SMP: CPU ownership changed during IPI to %u", cpu);
}

void smp_schedule_stop_proc(struct proc * p)
{
	if (proc_is_runnable(p))
		smp_schedule_sync(p, SCHED_IPI_STOP_PROC);
	else
		RTS_SET(p, RTS_PROC_STOP);
	assert(RTS_ISSET(p, RTS_PROC_STOP));
}

void smp_schedule_vminhibit(struct proc * p)
{
	if (proc_is_runnable(p))
		smp_schedule_sync(p, SCHED_IPI_VM_INHIBIT);
	else
		RTS_SET(p, RTS_VMINHIBIT);
	assert(RTS_ISSET(p, RTS_VMINHIBIT));
}

void smp_schedule_stop_proc_save_ctx(struct proc * p)
{
	/*
	 * stop the processes and force the complete context of the process to
	 * be saved (i.e. including FPU state and such)
	 */
	smp_schedule_sync(p, SCHED_IPI_STOP_PROC | SCHED_IPI_SAVE_CTX);
	assert(RTS_ISSET(p, RTS_PROC_STOP));
}

void smp_schedule_migrate_proc(struct proc * p, unsigned dest_cpu)
{
	/*
	 * stop the processes and force the complete context of the process to
	 * be saved (i.e. including FPU state and such)
	 */
	smp_schedule_sync(p, SCHED_IPI_STOP_PROC | SCHED_IPI_SAVE_CTX);
	assert(RTS_ISSET(p, RTS_PROC_STOP));
	
	/* assign the new cpu and let the process run again */
	p->p_cpu = dest_cpu;
	RTS_UNSET(p, RTS_PROC_STOP);
}

void smp_sched_handler(void)
{
	unsigned flgs;
	unsigned cpu = cpuid;

	flgs = sched_ipi_data[cpu].flags;

	if (flgs) {
		struct proc * p;
		p = (struct proc *)sched_ipi_data[cpu].data;

		if (flgs & SCHED_IPI_STOP_PROC) {
			RTS_SET(p, RTS_PROC_STOP);
		}
		if (flgs & SCHED_IPI_SAVE_CTX) {
			/* all context has been saved already, FPU remains */
			if (proc_used_fpu(p) &&
					get_cpulocal_var(fpu_owner) == p) {
				disable_fpu_exception();
				save_local_fpu(p, FALSE /*retain*/);
				/* we're preparing to migrate somewhere else */
				release_fpu(p);
			}
		}
		if (flgs & SCHED_IPI_VM_INHIBIT) {
			RTS_SET(p, RTS_VMINHIBIT);
		}
	}

	barrier();
	sched_ipi_data[cpu].flags = 0;
}

/*
 * This function gets always called only after smp_sched_handler() has been
 * already called. It only serves the purpose of acknowledging the IPI and
 * preempting the current process if the CPU was not idle.
 */
void smp_ipi_sched_handler(void)
{
	struct proc * curr;

	ipi_ack();

	curr = get_cpulocal_var(proc_ptr);
	if (curr->p_endpoint != IDLE) {
		RTS_SET(curr, RTS_PREEMPTED);
	}
}

