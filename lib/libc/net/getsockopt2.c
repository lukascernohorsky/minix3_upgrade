#include <sys/cdefs.h>
#include <sys/socket.h>

__RCSID("$NetBSD: getsockopt2 shim (davka AK) $");

int
getsockopt2(int s, int level, int optname, void *__restrict buf,
    socklen_t *__restrict bufsiz)
{
	return getsockopt(s, level, optname, buf, bufsiz);
}
