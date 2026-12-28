/* Host regression around real production helpers; only kernel IPC is mocked. */
#include <minix/service.h>
#include <sys/termios.h>
#include <sys/ttycom.h>
#include "tty.h"

static int calls;
int
sys_safecopyfrom(endpoint_t ep, cp_grant_id_t grant, vir_bytes off,
    vir_bytes dst, size_t count)
{
    (void)dst;
    if (ep != 42 || grant != 7 || off != 2 || count != 3)
        return EINVAL;
    ++calls;
    return EPERM;
}

int
_kernel_call(int call, message *m)
{
    if (call != SYS_DEVIO || m->m_lsys_krn_sys_devio.port != 0x3f8 ||
        m->m_lsys_krn_sys_devio.request != (_DIO_INPUT | _DIO_BYTE))
        return EINVAL;
    m->m_krn_lsys_sys_devio.value = 0xff;
    return EPERM;
}

int
main(void)
{
    tty_t tty;
    char data[] = "abcdef", out[4] = "zzz";
    u32_t value = 0x1234;
    memset(&tty, 0, sizeof(tty));
    tty.tty_outcaller = KERNEL;
    tty.tty_outlocal = data;
    tty.tty_outgrant = GRANT_INVALID;
    tty.tty_outcum = 2;
    tty.tty_outleft = 4;
    if ((uintptr_t)data <= UINT32_MAX ||
        tty_copy_output(&tty, out, 3) != OK || memcmp(out, "cde", 3) || calls)
        return 1;
    if (tty_copy_output(&tty, out, 5) != EINVAL || calls) return 2;
    tty.tty_outcaller = 42;
    tty.tty_outgrant = 7;
    if (tty_copy_output(&tty, out, 3) != EINVAL || calls) return 3;
    tty.tty_outlocal = NULL;
    if (tty_copy_output(&tty, out, 3) != EPERM || calls != 1 ||
        memcmp(out, "cde", 3)) return 4;
    tty.tty_outcaller = KERNEL;
    if (tty_copy_output(&tty, out, 3) != EINVAL || calls != 1) return 5;
    if (sys_inb(0x3f8, &value) != EPERM || value != 0x1234) return 6;
    return 0;
}
