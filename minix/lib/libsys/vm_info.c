
#include "syslib.h"

#include <string.h>
#include <minix/vm.h>

/*===========================================================================*
 *                                vm_info_stats				     *
 *===========================================================================*/
int vm_info_stats(struct vm_stats_info *vsi)
{
    message m;

    memset(&m, 0, sizeof(m));
#if MINIX_IPC_CONFIG_NATIVE_AMD64
    /* Aggregate VM counters fit in both native IPC envelopes. Avoid
     * cross-root copyout and never pass a caller pointer to VM. The
     * original VM_INFO ACL still governs the request. */
    if (!vsi) return EINVAL;
    m.m_lsys_vm_info.what = VMIW_STATS_INLINE;
    int r = _taskcall(VM_PROC_NR, VM_INFO, &m);
    if (r != OK) return r;
    const uint64_t *v = m.m_u64.data;
    if (v[0] != 4096 || v[2] > v[1] || v[3] > v[2] ||
        v[4] > v[1] - v[2]) return EIO;
    for (size_t i = 5; i < __arraycount(m.m_u64.data); ++i)
        if (v[i]) return EIO;
    vsi->vsi_pagesize = (unsigned int)v[0];
    vsi->vsi_total = v[1];
    vsi->vsi_free = v[2];
    vsi->vsi_largest = v[3];
    vsi->vsi_cached = v[4];
    return OK;
#else
    m.m_lsys_vm_info.what = VMIW_STATS;
    m.m_lsys_vm_info.ptr = vsi;
    return _taskcall(VM_PROC_NR, VM_INFO, &m);
#endif
}

/*===========================================================================*
 *                                vm_info_usage				     *
 *===========================================================================*/
int vm_info_usage(endpoint_t who, struct vm_usage_info *vui)
{
    message m;

    memset(&m, 0, sizeof(m));
    m.m_lsys_vm_info.what = VMIW_USAGE;
    m.m_lsys_vm_info.ep = who;
    m.m_lsys_vm_info.ptr = vui;

    return _taskcall(VM_PROC_NR, VM_INFO, &m);
}

/*===========================================================================*
 *                                vm_info_region			     *
 *===========================================================================*/
int vm_info_region(endpoint_t who, struct vm_region_info *vri,
	int count, vir_bytes *next)
{
    message m;
    int result;

    memset(&m, 0, sizeof(m));
    m.m_lsys_vm_info.what = VMIW_REGION;
    m.m_lsys_vm_info.ep = who;
    m.m_lsys_vm_info.count = count;
    m.m_lsys_vm_info.ptr = vri;
    m.m_lsys_vm_info.next = *next;

    if ((result = _taskcall(VM_PROC_NR, VM_INFO, &m)) != OK)
        return result;

    *next = m.m_lsys_vm_info.next;
    return m.m_lsys_vm_info.count;
}

