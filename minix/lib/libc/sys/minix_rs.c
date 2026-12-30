#define _SYSTEM	1
#define _MINIX_SYSTEM	1

#include <sys/cdefs.h>

#include <minix/com.h>
#include <minix/config.h>
#include <minix/ipc.h>
#include <minix/endpoint.h>
#include <minix/sysutil.h>
#include <minix/syslib.h>
#include <minix/const.h>
#include <minix/type.h>
#include <minix/ds.h>
#include <minix/rs.h>

#include <stdio.h>
#include <stdlib.h>
#include <errno.h>
#include <string.h>
#include <lib.h>

int minix_rs_lookup(const char *name, endpoint_t *value)
{
	message m;
	size_t len_key;

#if MINIX_IPC_CONFIG_NATIVE_AMD64
	_Static_assert(sizeof(m.m_rs_req.inline_name)==RS_MAX_LABEL_LEN,
	    "RS lookup label capacity");
	/* _SYSTEM uses negative kernel errors; libc errno is positive. */
	if (!name || !value) { errno = -EINVAL; return -1; }
	len_key = 0;
	while (len_key < 99 && name[len_key]) ++len_key;
	++len_key;
	if (len_key < 2 || len_key >= 100) { errno = -EINVAL; return -1; }
	if (len_key > sizeof(m.m_rs_req.inline_name)) { errno = -ESRCH; return -1; }
	memset(&m, 0, sizeof(m));
	m.m_rs_req.subtype = RS_LOOKUP_INLINE_VERSION;
	m.m_rs_req.name_len = len_key;
	memcpy(m.m_rs_req.inline_name, name, len_key);
#else
	len_key = strlen(name)+1;
	memset(&m, 0, sizeof(m));
	m.m_rs_req.name = name;
	m.m_rs_req.name_len = len_key;
#endif

	if (_syscall(RS_PROC_NR, RS_LOOKUP, &m) != -1) {
		*value = m.m_rs_req.endpoint;
		return OK;
	}

	return -1;
}

