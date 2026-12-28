#include <minix/service.h>
#include <sys/termios.h>
#include <sys/ttycom.h>
#include "tty.h"

/* Copy from a driver-owned synchronous buffer or the caller's grant.
 * The two representations must never be interchanged. */
int
tty_copy_output(const tty_t *tp, void *dst, size_t count)
{
  if (count > tp->tty_outleft || count > SIZE_MAX - tp->tty_outcum)
    return EINVAL;
  if (tp->tty_outcaller == KERNEL) {
    if (tp->tty_outlocal == NULL)
      return EINVAL;
    memcpy(dst, tp->tty_outlocal + tp->tty_outcum, count);
    return OK;
  }
  if (tp->tty_outlocal != NULL)
    return EINVAL;
  return sys_safecopyfrom(tp->tty_outcaller, tp->tty_outgrant,
      tp->tty_outcum, (vir_bytes)dst, count);
}
