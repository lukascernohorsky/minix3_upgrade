/* This file contains essentially the MP handling code of the Minix kernel.
 *
 * Changes:
 *   Apr 1,  2008     Added SMP support.
 */

#define _SMP

#include <unistd.h>
#include <assert.h>
#include <stdlib.h>
#include <string.h>
#include <machine/cmos.h>
#include <machine/bios.h>

#include "kernel/kernel.h"
#include "kernel/smp.h"
#include "apic.h"
#include "acpi.h"
#include "kernel/clock.h"

#include "glo.h"

void trampoline(void);

/*
 * arguments for trampoline. We need to pass the logical cpu id, gdt and idt.
 * They have to be in location which is reachable using absolute addressing in
 * 16-bit mode
 */
extern volatile u32_t __ap_id, __ap_pt;
extern volatile struct desctableptr_s __ap_gdt, __ap_idt;
extern u32_t __ap_gdt_tab, __ap_idt_tab;
extern void * __trampoline_end;

extern u32_t busclock[CONFIG_MAX_CPUS];
extern int panicking;

static int volatile ap_cpu_ready;
static int volatile cpu_down;

/* xAPIC physical destination 0xff is reserved for broadcast. */
#define APIC_BROADCAST_ID 0xffU
unsigned char cpuid2apicid[CONFIG_MAX_CPUS];

SPINLOCK_DEFINE(smp_cpu_lock)
SPINLOCK_DEFINE(dispq_lock)

static void smp_reinit_vars(void);

/* These are initialized in protect.c */
extern struct segdesc_s gdt[GDT_SIZE];
extern struct gatedesc_s idt[IDT_SIZE];
extern struct tss_s tss[CONFIG_MAX_CPUS];
extern int prot_init_done;	/* Indicates they are ready */

static phys_bytes trampoline_base;

static u32_t ap_lin_addr(void *vaddr)
{
	assert(trampoline_base);
	return (u32_t) vaddr - (u32_t) &trampoline + trampoline_base;
}

/*
 * copies the 16-bit AP trampoline code to the first 1M of memory
 */
void copy_trampoline(void)
{
	unsigned tramp_size, tramp_start = (unsigned)&trampoline;;

	/* The trampoline code/data is made to be page-aligned. */
	assert(!(tramp_start % I386_PAGE_SIZE));

	tramp_size = (unsigned) &__trampoline_end - tramp_start;
	trampoline_base = alloc_lowest(&kinfo, tramp_size);

	/* The memory allocator finds the lowest available memory.. 
	 * Verify it's low enough
	 */
	assert(trampoline_base + tramp_size < (1 << 20));

	/* prepare gdt and idt for the new cpus; make copies
	 * of both the tables and the descriptors of them
	 * in their boot addressing environment.
	 */
	assert(prot_init_done);
	memcpy(&__ap_gdt_tab, gdt, sizeof(gdt));
	memcpy(&__ap_idt_tab, idt, sizeof(idt));
	__ap_gdt.base = ap_lin_addr(&__ap_gdt_tab);
	__ap_gdt.limit = sizeof(gdt)-1;
	__ap_idt.base = ap_lin_addr(&__ap_idt_tab);
	__ap_idt.limit = sizeof(idt)-1;

	if (phys_copy((phys_bytes)trampoline, trampoline_base, tramp_size))
		panic("SMP: cannot copy AP trampoline");
}

extern int booting_cpu;	/* tell protect.c what to do */

static void smp_start_aps(void)
{
	unsigned cpu;
	u32_t biosresetvector;
	int failed = 0;
	unsigned polls, intervals;
	phys_bytes __ap_id_phys;
	struct proc *bootstrap_pt = get_cpulocal_var(ptproc);

	/* TODO hack around the alignment problem */

	if (phys_copy(0x467, (phys_bytes)&biosresetvector, sizeof(biosresetvector)))
		panic("SMP: cannot save BIOS reset vector");

	assert(bootstrap_pt);
	assert(bootstrap_pt->p_seg.p_cr3);
	__ap_pt  = bootstrap_pt->p_seg.p_cr3;
	assert(__ap_pt);

	copy_trampoline();

	/* New locations for cpu id, pagetable root */
	__ap_id_phys = trampoline_base +
		(phys_bytes) &__ap_id - (phys_bytes)&trampoline;

	/* okay, we're ready to go.  boot all of the ap's now.  we loop through
	 * using the processor's apic id values.
	 */
	for (cpu = 0; cpu < ncpus; cpu++) {
		ap_cpu_ready = -1;
		/* Don't send INIT/SIPI to boot cpu.  */
		if((apicid() == cpuid2apicid[cpu]) && 
				(apicid() == bsp_lapic_id)) {
			continue;
		}

		__ap_id = booting_cpu = cpu;
		if (phys_copy((phys_bytes)&__ap_id, __ap_id_phys, sizeof(__ap_id))) {
			/* No INIT has been sent yet. Do not start this AP with
			 * a stale logical ID. Restore the vector below. */
			printf("SMP: cannot copy ID for CPU %u\n", cpu);
			break;
		}
		mfence();
		if (apic_send_init_ipi(cpu, trampoline_base) ||
				apic_send_startup_ipi(cpu, trampoline_base)) {
			printf("SMP: failed to signal CPU %u\n", cpu);
			failed = 1;
			break;
		}

		/* Five seconds in short slices, plus a stalled timer guard. */
		polls = 100000000U;
		intervals = 50;
		lapic_set_timer_one_shot(100000);
		while (polls && intervals) {
			if (ap_cpu_ready == cpu) {
				cpu_set_flag(cpu, CPU_HAS_ENTERED);
				break;
			}
			--polls;
			if (!lapic_read(LAPIC_TIMER_CCR) && --intervals)
				lapic_set_timer_one_shot(100000);
			arch_pause();
		}
		if (!polls || !intervals) {
			/* A late AP could consume the next CPU's trampoline ID. */
			printf("SMP: timeout entering CPU %u\n", cpu);
			failed = 1;
			break;
		}
	}

	if (phys_copy((phys_bytes)&biosresetvector, 0x467, sizeof(biosresetvector)))
		panic("SMP: cannot restore BIOS reset vector");

	outb(RTC_INDEX, 0xF);
	outb(RTC_IO, 0);
	/* A break (including a failed trampoline ID copy) leaves
	 * the BSP waiting for APs that were never started. */
	if (cpu < ncpus) {
		printf("SMP: incomplete launch at CPU %u\n", cpu);
		reset();
	}

	if (failed)
		reset();
	bsp_finish_booting();
	NOT_REACHABLE;
}

/* No scheduler ticks are required during shutdown. Also bound the number
 * of polls in case the local timer is stuck. The ordinary IPI path waits
 * indefinitely for the ICR, so use a dedicated shutdown transaction. */
static int stop_peer(unsigned cpu)
{
	unsigned polls = 10000000;
	u32_t hi;

	cpu_down = -1;
	barrier();
	lapic_set_timer_one_shot(1000000);
	while (lapic_read(LAPIC_ICR1) & APIC_ICR_DELIVERY_PENDING) {
		if (!--polls || !lapic_read(LAPIC_TIMER_CCR))
			return 0;
		arch_pause();
	}

	hi = lapic_read(LAPIC_ICR2) & 0x00ffffffU;
	lapic_write(LAPIC_ICR2, hi | ((u32_t)cpuid2apicid[cpu] << 24));
	lapic_write(LAPIC_ICR1, APIC_ICR_DEST_FIELD | APIC_SMP_CPU_HALT_VECTOR);
	while (cpu_down != (int)cpu) {
		if (!--polls || !lapic_read(LAPIC_TIMER_CCR))
			return 0;
		arch_pause();
	}
	barrier();
	return 1;
}

int smp_shutdown_aps(void)
{
	unsigned cpu;

	if (ncpus > 1) {
		/* The target must acquire and release the kernel lock. */
		BKL_UNLOCK();
		for (cpu = 0; cpu < ncpus; cpu++) {
			if (cpu == cpuid || !cpu_is_ready(cpu))
				continue;
			if (!stop_peer(cpu)) {
				printf("SMP: timeout stopping CPU %u, APIC %u\n",
				    cpu, (unsigned)cpuid2apicid[cpu]);
				/* Do not claim a stopped CPU or tear down shared
				 * interrupt routing while a peer may still run. */
				return 0;
			}
			cpu_clear_flag(cpu, CPU_IS_READY);
		}
	}
	ioapic_disable_all();
	lapic_disable();
	ncpus = 1;
	lapic_addr = lapic_eoi_addr = 0;
	return 1;
}

static void ap_finish_booting(void)
{
	unsigned cpu = cpuid;

	/* The BSP may reuse the trampoline now. This is not online status. */
	barrier();
	ap_cpu_ready = (int)cpu;

	/* Serialize the shared PIT channel 2 across booting CPUs. */
	spinlock_lock(&boot_lock);
	BKL_LOCK();

	/* The trampoline used the bootstrap page directory. The BSP has
	 * installed VM's replacement and published the virtual MMIO addresses
	 * before dropping the BKL. Load that same directory on this CPU
	 * before touching LAPIC registers or printing via mapped video memory. */
	switch_address_space(proc_addr(VM_PROC_NR));

	cpu_identify();

	if (!lapic_enable(cpu))
		panic("SMP: cannot enable LAPIC on CPU %u", cpu);
	fpu_init();

	if (app_cpu_init_timer(system_hz)) {
		panic("FATAL : failed to initialize timer interrupts CPU %d, "
				"cannot continue without any clock source!", cpu);
	}

	/* FIXME assign CPU local idle structure */
	get_cpulocal_var(proc_ptr) = get_cpulocal_var_ptr(idle_proc);
	get_cpulocal_var(bill_ptr) = get_cpulocal_var_ptr(idle_proc);

	ap_boot_finished(cpu);
	printf("CPU %u is up\n", cpu);
	spinlock_unlock(&boot_lock);

	switch_to_user();
	NOT_REACHABLE;
}

void smp_ap_boot(void)
{
	switch_k_stack((char *)get_k_stack_top(__ap_id) -
			X86_STACK_TOP_RESERVED, ap_finish_booting);
}

static void smp_reinit_vars(void)
{
	lapic_addr = lapic_eoi_addr = 0;
	ioapic_enabled = 0;

	ncpus = 1;
}

static void tss_init_all(void)
{
	unsigned cpu;

	for(cpu = 0; cpu < ncpus ; cpu++)
		tss_prepare(cpu, get_k_stack_top(cpu));
}

/* Search only populated slots. Never infer CPU zero from a missing ID. */
static int logical_cpu(unsigned id)
{
	unsigned i;

	for (i = 0; i < ncpus; i++)
		if (cpuid2apicid[i] == id)
			return (int)i;
	return -1;
}

static int discover_cpus(void)
{
	struct acpi_madt_lapic * cpu;

	while (ncpus < CONFIG_MAX_CPUS && (cpu = acpi_get_lapic_next())) {
		if (cpu->apic_id == APIC_BROADCAST_ID ||
		    logical_cpu(cpu->apic_id) >= 0) {
			printf("SMP: skipping invalid or duplicate APIC ID %u\n",
			    (unsigned)cpu->apic_id);
			continue;
		}
		cpuid2apicid[ncpus] = cpu->apic_id;
		printf("CPU %3d local APIC id %3d\n", ncpus, cpu->apic_id);
		ncpus++;
	}

	return ncpus;
}

void smp_init (void)
{
	int bsp;

	/* read the MP configuration */
	if (!cpu_feature_apic_on_chip() || !discover_cpus()) {
		ncpus = 1;
		goto uniproc_fallback;
	}

	lapic_addr = LOCAL_APIC_DEF_ADDR;
	ioapic_enabled = 0;

	bsp = logical_cpu(apicid());
	if (bsp < 0) {
		printf("SMP: boot APIC missing from usable MADT entries\n");
		lapic_addr = 0;
		goto uniproc_fallback;
	}
	bsp_cpu_id = (unsigned)bsp;
	tss_init_all();

	if (!lapic_enable(bsp_cpu_id)) {
		printf("ERROR : failed to initialize BSP Local APIC\n");
		goto uniproc_fallback;
	}

	bsp_lapic_id = apicid();
	
	acpi_init();

	if (!detect_ioapics()) {
		lapic_disable();
		lapic_addr = 0x0;
		goto uniproc_fallback;
	}

	ioapic_enable_all();
	
	if (ioapic_enabled)
		machine.apic_enabled = 1;

	/* set smp idt entries. */ 
	apic_idt_init(0); /* Not a reset ! */
	idt_reload();

	BOOT_VERBOSE(printf("SMP initialized\n"));

	/* tss_init_all rebuilt available descriptors, including the BSP. */
	tss_load_local(bsp_cpu_id);
	switch_k_stack((char *)get_k_stack_top(bsp_cpu_id) -
			X86_STACK_TOP_RESERVED, smp_start_aps);
	
	return;

uniproc_fallback:
	bsp_cpu_id = 0;
	tss_init(0, get_k_stack_top(0));
	apic_idt_init(1); /* Reset to PIC idt ! */
	idt_reload();
	smp_reinit_vars (); /* revert to a single proc system. */
	intr_init(0); /* no auto eoi */
	printf("WARNING : SMP initialization failed\n");
}
	
void arch_smp_halt_cpu(void)
{
	unsigned cpu = cpuid;

	/* The interrupt handler has acknowledged the IPI and stopped its
	 * timer. Publish completion only after relinquishing the kernel lock.
	 * halt_cpu() enables interrupts and is unsuitable for a stopped AP. */
	__asm__ volatile ("cli" ::: "memory");
	BKL_UNLOCK();
	barrier();
	cpu_down = (int)cpu;
	for (;;)
		__asm__ volatile ("hlt" ::: "memory");
}

void arch_send_smp_schedule_ipi(unsigned cpu)
{
	apic_send_ipi(APIC_SMP_SCHED_PROC_VECTOR, cpu, APIC_IPI_DEST);
}
