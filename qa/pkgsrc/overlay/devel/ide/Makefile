DISTNAME= ide-0.1.0.20261227
CATEGORIES= devel editors
MASTER_SITES= # verified local distfile only
EXTRACT_SUFX= .tar.gz
HOMEPAGE= https://github.com/lukascernohorsky/IDE
COMMENT= Native Tcl/Tk development environment
LICENSE= apache-2.0
USE_LANGUAGES= c
USE_TOOLS+= pkg-config
HAS_CONFIGURE= yes
TEST_TARGET= check
MAKE_FLAGS+= PREFIX=${PREFIX} CFLAGS=${CFLAGS:Q}
INSTALLATION_DIRS= bin share/ide
BUILDLINK_API_DEPENDS.tcl+= tcl>=8.6
BUILDLINK_API_DEPENDS.tk+= tk>=8.6
.include "options.mk"

do-configure:
	cd ${WRKSRC} && ${SETENV} ${CONFIGURE_ENV} CC=${CC:Q} ${PREFIX}/bin/tclsh configure.tcl --prefix=${PREFIX:Q} ${IDE_AI_ARGS}

.include "../../lang/tcl/buildlink3.mk"
.include "../../x11/tk/buildlink3.mk"
.include "../../mk/bsd.pkg.mk"
