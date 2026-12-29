#ifndef MINIX_NATIVE_RS_RESTRICT_H
#define MINIX_NATIVE_RS_RESTRICT_H

/*
 * An initial native service may only retain or narrow its current
 * effective privileges through this restricted runtime path. The
 * ordinary kernel-call dispatch and privilege handler remain authoritative.
 * Active IPC peer permissions (including reciprocal permissions) are
 * checked separately against the live process table.
 */
/* cause_sig() resolves SELF to the target's full endpoint. Preserve
 * the existing primary representation for that exact equivalence,
 * rather than changing live state. Other primary endpoints and the
 * backup manager/initialization flags are not interchangeable. */
static inline void
amd64_rs_preserve_self_manager(const struct priv *current, struct priv *next,
    endpoint_t target)
{
    if ((current->s_sig_mgr==target && next->s_sig_mgr==SELF) ||
        (current->s_sig_mgr==SELF && next->s_sig_mgr==target))
        next->s_sig_mgr=current->s_sig_mgr;
}

/* Exact scheduling arguments from the already authenticated ordinary
 * edit. Native bootstrap supports kernel scheduling on the current CPU
 * and the range used by the shipped service configuration (up to 500 ms,
 * no kernel task queue). This does not confer any privilege or permit
 * migration, a scheduler change or arbitrary scheduling of a peer. */
static inline int
amd64_rs_edit_schedule_matches(int configured_priority, int configured_quantum,
    int configured_cpu, int priority, int quantum, int cpu, int current_cpu,
    int task_queue, int queues)
{
    return priority==configured_priority && quantum==configured_quantum &&
        cpu==configured_cpu && priority>task_queue && priority<queues &&
        quantum>0 && quantum<=500 &&
        (cpu==-1 || cpu==current_cpu);
}

enum amd64_rs_policy_issue {
    AMD64_RS_POLICY_OK,
    AMD64_RS_POLICY_IDENTITY,
    AMD64_RS_POLICY_FLAGS,
    AMD64_RS_POLICY_SIGNAL,
    AMD64_RS_POLICY_TRAPS,
    AMD64_RS_POLICY_CALLS,
    AMD64_RS_POLICY_IRQ,
    AMD64_RS_POLICY_IO,
    AMD64_RS_POLICY_MEM
};

static enum amd64_rs_policy_issue
amd64_rs_policy_issue(const struct priv *old, const struct priv *next)
{
    const unsigned restrict_flags = CHECK_IRQ | CHECK_IO_PORT | CHECK_MEM;
    unsigned before = (unsigned short)old->s_flags;
    unsigned after = (unsigned short)next->s_flags;

    if (old->s_id != next->s_id || old->s_proc_nr != next->s_proc_nr)
        return AMD64_RS_POLICY_IDENTITY;
    if ((before & ~restrict_flags) != (after & ~restrict_flags) ||
        (before & restrict_flags & ~after))
        return AMD64_RS_POLICY_FLAGS;
    if (old->s_init_flags != next->s_init_flags ||
        old->s_sig_mgr != next->s_sig_mgr ||
        old->s_bak_sig_mgr != next->s_bak_sig_mgr)
        return AMD64_RS_POLICY_SIGNAL;
    if ((unsigned short)next->s_trap_mask & ~(unsigned short)old->s_trap_mask)
        return AMD64_RS_POLICY_TRAPS;
    for (unsigned i = 0; i < SYS_CALL_MASK_SIZE; ++i)
        if (next->s_k_call_mask[i] & ~old->s_k_call_mask[i])
            return AMD64_RS_POLICY_CALLS;

    /* For a newly restricted table, only an empty allow-list is admitted.
     * With an already restricted table, every retained entry must have
     * been permitted before. */
    if (after & CHECK_IRQ) {
        if (next->s_nr_irq < 0 || next->s_nr_irq > NR_IRQ ||
            ((before & CHECK_IRQ) &&
             (old->s_nr_irq < 0 || old->s_nr_irq > NR_IRQ)) ||
            (!(before & CHECK_IRQ) && next->s_nr_irq))
            return AMD64_RS_POLICY_IRQ;
        for (int i=0; i<next->s_nr_irq; ++i) {
            int found=0;
            for (int j=0; j<old->s_nr_irq; ++j)
                if (next->s_irq_tab[i]==old->s_irq_tab[j]) found=1;
            if (!found) return AMD64_RS_POLICY_IRQ;
        }
    }
    if (after & CHECK_IO_PORT) {
        if (next->s_nr_io_range < 0 || next->s_nr_io_range > NR_IO_RANGE ||
            ((before & CHECK_IO_PORT) &&
             (old->s_nr_io_range < 0 || old->s_nr_io_range > NR_IO_RANGE)) ||
            (!(before & CHECK_IO_PORT) && next->s_nr_io_range))
            return AMD64_RS_POLICY_IO;
        for (int i=0; i<next->s_nr_io_range; ++i) {
            int found=0;
            if (next->s_io_tab[i].ior_base>next->s_io_tab[i].ior_limit)
                return AMD64_RS_POLICY_IO;
            for (int j=0; j<old->s_nr_io_range; ++j)
                if (next->s_io_tab[i].ior_base>=old->s_io_tab[j].ior_base &&
                    next->s_io_tab[i].ior_limit<=old->s_io_tab[j].ior_limit)
                    found=1;
            if (!found) return AMD64_RS_POLICY_IO;
        }
    }
    if (after & CHECK_MEM) {
        if (next->s_nr_mem_range < 0 || next->s_nr_mem_range > NR_MEM_RANGE ||
            ((before & CHECK_MEM) &&
             (old->s_nr_mem_range < 0 || old->s_nr_mem_range > NR_MEM_RANGE)) ||
            (!(before & CHECK_MEM) && next->s_nr_mem_range))
            return AMD64_RS_POLICY_MEM;
        for (int i=0; i<next->s_nr_mem_range; ++i) {
            int found=0;
            if (next->s_mem_tab[i].mr_base>next->s_mem_tab[i].mr_limit)
                return AMD64_RS_POLICY_MEM;
            for (int j=0; j<old->s_nr_mem_range; ++j)
                if (next->s_mem_tab[i].mr_base>=old->s_mem_tab[j].mr_base &&
                    next->s_mem_tab[i].mr_limit<=old->s_mem_tab[j].mr_limit)
                    found=1;
            if (!found) return AMD64_RS_POLICY_MEM;
        }
    }
    return AMD64_RS_POLICY_OK;
}

static inline int
amd64_rs_policy_restricts(const struct priv *old, const struct priv *next)
{
    return amd64_rs_policy_issue(old,next)==AMD64_RS_POLICY_OK;
}
#endif
