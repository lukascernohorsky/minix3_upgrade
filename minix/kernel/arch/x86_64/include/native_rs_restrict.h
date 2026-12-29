#ifndef MINIX_NATIVE_RS_RESTRICT_H
#define MINIX_NATIVE_RS_RESTRICT_H

/*
 * An initial native service may only retain or narrow its current
 * effective privileges through this restricted runtime path. The
 * ordinary kernel-call dispatch and privilege handler remain authoritative.
 * Active IPC peer permissions (including reciprocal permissions) are
 * checked separately against the live process table.
 */
static int
amd64_rs_policy_restricts(const struct priv *old, const struct priv *next)
{
    const unsigned restrict_flags = CHECK_IRQ | CHECK_IO_PORT | CHECK_MEM;
    unsigned before = (unsigned short)old->s_flags;
    unsigned after = (unsigned short)next->s_flags;

    if (old->s_id != next->s_id || old->s_proc_nr != next->s_proc_nr ||
        (before & ~restrict_flags) != (after & ~restrict_flags) ||
        (before & restrict_flags & ~after) ||
        old->s_init_flags != next->s_init_flags ||
        old->s_sig_mgr != next->s_sig_mgr ||
        old->s_bak_sig_mgr != next->s_bak_sig_mgr ||
        ((unsigned short)next->s_trap_mask & ~(unsigned short)old->s_trap_mask))
        return 0;
    for (unsigned i = 0; i < SYS_CALL_MASK_SIZE; ++i)
        if (next->s_k_call_mask[i] & ~old->s_k_call_mask[i])
            return 0;

    /* For a newly restricted table, only an empty allow-list is admitted.
     * With an already restricted table, every retained entry must have
     * been permitted before. */
    if (after & CHECK_IRQ) {
        if (next->s_nr_irq < 0 || next->s_nr_irq > NR_IRQ ||
            ((before & CHECK_IRQ) &&
             (old->s_nr_irq < 0 || old->s_nr_irq > NR_IRQ)) ||
            (!(before & CHECK_IRQ) && next->s_nr_irq))
            return 0;
        for (int i=0; i<next->s_nr_irq; ++i) {
            int found=0;
            for (int j=0; j<old->s_nr_irq; ++j)
                if (next->s_irq_tab[i]==old->s_irq_tab[j]) found=1;
            if (!found) return 0;
        }
    }
    if (after & CHECK_IO_PORT) {
        if (next->s_nr_io_range < 0 || next->s_nr_io_range > NR_IO_RANGE ||
            ((before & CHECK_IO_PORT) &&
             (old->s_nr_io_range < 0 || old->s_nr_io_range > NR_IO_RANGE)) ||
            (!(before & CHECK_IO_PORT) && next->s_nr_io_range))
            return 0;
        for (int i=0; i<next->s_nr_io_range; ++i) {
            int found=0;
            if (next->s_io_tab[i].ior_base>next->s_io_tab[i].ior_limit)
                return 0;
            for (int j=0; j<old->s_nr_io_range; ++j)
                if (next->s_io_tab[i].ior_base>=old->s_io_tab[j].ior_base &&
                    next->s_io_tab[i].ior_limit<=old->s_io_tab[j].ior_limit)
                    found=1;
            if (!found) return 0;
        }
    }
    if (after & CHECK_MEM) {
        if (next->s_nr_mem_range < 0 || next->s_nr_mem_range > NR_MEM_RANGE ||
            ((before & CHECK_MEM) &&
             (old->s_nr_mem_range < 0 || old->s_nr_mem_range > NR_MEM_RANGE)) ||
            (!(before & CHECK_MEM) && next->s_nr_mem_range))
            return 0;
        for (int i=0; i<next->s_nr_mem_range; ++i) {
            int found=0;
            if (next->s_mem_tab[i].mr_base>next->s_mem_tab[i].mr_limit)
                return 0;
            for (int j=0; j<old->s_nr_mem_range; ++j)
                if (next->s_mem_tab[i].mr_base>=old->s_mem_tab[j].mr_base &&
                    next->s_mem_tab[i].mr_limit<=old->s_mem_tab[j].mr_limit)
                    found=1;
            if (!found) return 0;
        }
    }
    return 1;
}
#endif
