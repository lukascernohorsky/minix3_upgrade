#	$NetBSD: Makefile,v 1.1 2009/08/18 20:21:59 skrll Exp $

SUBDIR+= libopcodes libbfd libiberty

.include <bsd.subdir.mk>

.if defined(__MINIX)
# Fetch once in the parent make before recursing into any Binutils library.
# Child makes must see the completed source tree when resolving .PATH entries.
GNUHOSTDIST=	${NETBSDSRCDIR}/external/gpl3/binutils/dist
MODULE=		binutils
.include "${.CURDIR}/../../../../minix/Makefile.fetchgnu"

binutils-fetch: .PHONY .NOTMAIN ${fetch_done}
	@${HOST_SH} ${GNUHOSTDIST:H}/fetch.sh

.for targ in all depend dependall includes install
.for dir in ${SUBDIR}
.if target(${targ}-${dir})
${targ}-${dir}: binutils-fetch
.endif
.endfor
.endfor
.endif
