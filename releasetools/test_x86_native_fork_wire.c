#include <stddef.h>
#include <minix/ipc.h>
#include <minix/com.h>
_Static_assert(offsetof(mess_lsys_krn_sys_fork, endpt)==0,"request endpoint");
_Static_assert(offsetof(mess_lsys_krn_sys_fork, slot)==4,"request slot");
_Static_assert(offsetof(mess_lsys_krn_sys_fork, flags)==8,"request flags");
_Static_assert(offsetof(mess_krn_lsys_sys_fork, endpt)==0,"reply endpoint");
#if defined(__LP64__)
_Static_assert(offsetof(mess_krn_lsys_sys_fork,msgaddr)==8,"native reply aliases request flags");
_Static_assert(sizeof(((mess_krn_lsys_sys_fork *)0)->msgaddr)==8,"native delivery address");
#else
_Static_assert(offsetof(mess_krn_lsys_sys_fork,msgaddr)==4,"legacy reply only aliases request slot");
_Static_assert(sizeof(((mess_krn_lsys_sys_fork *)0)->msgaddr)==4,"legacy delivery address");
#endif
_Static_assert(PFF_VMINHIBIT==1,"original inhibit flag");
