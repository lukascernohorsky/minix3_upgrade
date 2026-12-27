DISTNAME= agent-0.1.0.20261227.113
CATEGORIES= devel
MASTER_SITES= # verified local distfile only
EXTRACT_SUFX= .tar.gz
HOMEPAGE= https://github.com/lukascernohorsky/agent
COMMENT= Standalone text client for configured local models
LICENSE= apache-2.0
USE_LANGUAGES= c
USE_TOOLS+= pkg-config
TEST_DEPENDS+= tcl>=8.6:../../lang/tcl
MAKE_FLAGS+= LIBAI_INCLUDE=${BUILDLINK_PREFIX.libai}/include/libai
MAKE_FLAGS+= LIBAI_ARCHIVE=${BUILDLINK_PREFIX.libai}/lib/libai.a
MAKE_FLAGS+= TCLSH=${PREFIX}/bin/tclsh TOKEN_USAGE_CPPFLAGS=-DAGENT_ENABLE_TOKEN_USAGE
TEST_TARGET= check
INSTALLATION_DIRS= bin share/agent
BUILDLINK_API_DEPENDS.libai+= libai>=0.1.0.20261227

do-install:
	${INSTALL_PROGRAM} ${WRKSRC}/build/agent ${DESTDIR}${PREFIX}/bin/agent
	${INSTALL_DATA} ${WRKSRC}/ui/terminal.tcl ${DESTDIR}${PREFIX}/share/agent/terminal.tcl
	${INSTALL_DATA} ${WRKSRC}/ui/gui.tcl ${DESTDIR}${PREFIX}/share/agent/gui.tcl
	${INSTALL_DATA} ${WRKSRC}/ui/text.tcl ${DESTDIR}${PREFIX}/share/agent/text.tcl

.include "../../devel/libai/buildlink3.mk"
.include "../../www/curl/buildlink3.mk"
.include "../../mk/bsd.pkg.mk"
