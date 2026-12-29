/* SYS_SETTIME: update the common wall clock or schedule an adjustment.
 * The system-call dispatcher checks the caller's kernel-call privilege.
 */
#include "kernel/system.h"
#include <minix/endpoint.h>
#include <time.h>
#include <stdint.h>
#include <limits.h>

int do_settime(struct proc * caller, message * m_ptr)
{
  const time_t sec = m_ptr->m_lsys_krn_sys_settime.sec;
  const long nsec = m_ptr->m_lsys_krn_sys_settime.nsec;
  const uint32_t hz = system_hz;
  int64_t fraction;

  if (m_ptr->m_lsys_krn_sys_settime.clock_id != CLOCK_REALTIME || !hz)
    return EINVAL;

  /* adjtime can express a signed fractional correction. Validate before
   * multiplication, then check the actual signed 32-bit adjustment field.
   * Using the full ratio preserves tick conversion even when HZ is not a
   * divisor of one billion.
   */
  if (m_ptr->m_lsys_krn_sys_settime.now == 0) {
    int64_t whole, ticks;
    if (nsec <= -1000000000L || nsec >= 1000000000L)
      return EINVAL;
    if (sec < INT64_MIN / hz || sec > INT64_MAX / hz)
      return EOVERFLOW;
    whole = sec * (int64_t)hz;
    fraction = (int64_t)nsec * hz / 1000000000L;
    if ((fraction > 0 && whole > INT64_MAX - fraction) ||
        (fraction < 0 && whole < INT64_MIN - fraction))
      return EOVERFLOW;
    ticks = whole + fraction;
    if (ticks < INT32_MIN || ticks > INT32_MAX)
      return EOVERFLOW;
    set_adjtime_delta((int32_t)ticks);
    return OK;
  }

  if (nsec < 0 || nsec >= 1000000000L)
    return EINVAL;
  fraction = (int64_t)nsec * hz / 1000000000L;

  /* clock_t is unsigned; its representable tick range, not host LONG_MAX,
   * governs whether we can preserve the current epoch. Unsigned subtraction
   * after the signed ordering check cannot overflow even at time_t limits.
   */
  const time_t boot = get_boottime();
  const uint64_t max_ticks = (clock_t)-1;
  if (sec >= boot) {
    const uint64_t elapsed = (uint64_t)sec - (uint64_t)boot;
    if (elapsed <= (max_ticks - (uint64_t)fraction) / hz) {
      set_realtime((clock_t)(elapsed * hz + (uint64_t)fraction));
      return OK;
    }
  }

  /* As in the original implementation, rebase an earlier or unrepresentable
   * wall clock at the requested whole second, retaining the fractional tick.
   */
  set_boottime(sec);
  set_realtime((clock_t)fraction);
  return OK;
}
