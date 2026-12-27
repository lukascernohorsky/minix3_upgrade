/* A single bounded writer, with no I/O permissions in ring 3. */
#include "pair.h"
__attribute__((noreturn, section(".start"))) void
_start(void)
{
    struct delivery d;
    for (;;) {
        if (trap(BOOT_RECEIVE, (uintptr_t)&d) ||
            d.msg.m_source != 2 || d.msg.m_type != VFS_WRITE ||
            d.msg.m_lc_vfs_readwrite.fd != 1 ||
            d.msg.m_lc_vfs_readwrite.len > sizeof(d.bytes))
            __builtin_trap();
        for (size_t i = 0; i < d.msg.m_lc_vfs_readwrite.len; i++)
            if (trap(BOOT_PUTC, d.bytes[i]))
                __builtin_trap();
#ifdef BOOT_MONITOR
        message reply = {0};
        reply.m_type = d.msg.m_lc_vfs_readwrite.len;
        if (trap(BOOT_REPLY, (uintptr_t)&reply))
#else
        if (trap(BOOT_REPLY, d.msg.m_lc_vfs_readwrite.len))
#endif
            __builtin_trap();
    }
}
