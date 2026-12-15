/*	$NetBSD: getentropy.c,v 1.3 2022/05/31 13:42:59 riastradh Exp $	*/

/*-
 * Copyright (c) 2020 The NetBSD Foundation, Inc.
 * All rights reserved.
 *
 * This code is derived from software contributed to The NetBSD Foundation
 * by Nia Alarie.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY THE NETBSD FOUNDATION, INC. AND CONTRIBUTORS
 * ``AS IS'' AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED
 * TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
 * PURPOSE ARE DISCLAIMED.  IN NO EVENT SHALL THE FOUNDATION OR CONTRIBUTORS
 * BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
 * CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
 * SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
 * INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
 * CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
 * ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
 * POSSIBILITY OF SUCH DAMAGE.
 */

#include <sys/cdefs.h>
__RCSID("$NetBSD: getentropy.c,v 1.3 2022/05/31 13:42:59 riastradh Exp $");

#include "namespace.h"

#include <sys/param.h>
#if defined(__minix)
#include <sys/fcntl.h>
#else
#include <sys/sysctl.h>
#endif

#include <errno.h>
#include <limits.h>
#include <unistd.h>

#ifdef __weak_alias
__weak_alias(getentropy,_getentropy)
#endif

__CTASSERT(GETENTROPY_MAX == 256);

int
getentropy(void *buf, size_t buflen)
{
#if defined(__minix)
	size_t off = 0;
	ssize_t n;
	int fd, error;
#else
	size_t len = buflen;
	int name[2] = { CTL_KERN, KERN_ARND };
#endif

	if (buf == NULL && buflen > 0) {
		errno = EFAULT;
		return -1;
	}

	if (buflen > 256) {
		errno = EINVAL;
		return -1;
	}

#if defined(__minix)
	/* MINIX exposes entropy through its random driver, not KERN_ARND.
	 * Do not fabricate entropy or report a short read as success.
	 */
	if (buflen == 0)
		return 0;
	do {
		fd = open("/dev/urandom", O_RDONLY);
	} while (fd == -1 && errno == EINTR);
	if (fd == -1)
		return -1;
	while (off < buflen) {
		n = read(fd, (char *)buf + off, buflen - off);
		if (n == -1 && errno == EINTR)
			continue;
		if (n <= 0) {
			error = n == 0 ? EIO : errno;
			(void)close(fd);
			errno = error;
			return -1;
		}
		off += (size_t)n;
	}
	(void)close(fd);
	return 0;
#else
	return sysctl(name, 2, buf, &len, NULL, 0);
#endif
}
