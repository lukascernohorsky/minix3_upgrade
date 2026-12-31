# Local candidate overlay; native MINIX qualification pending.
DISTNAME= libai-0.1.0.20261227
CATEGORIES= devel
MASTER_SITES= # verified local distfile only
EXTRACT_SUFX= .tar.gz
HOMEPAGE= https://github.com/lukascernohorsky/libai
COMMENT= Standalone text chat and model-list client library
LICENSE= apache-2.0
USE_LANGUAGES= c
USE_TOOLS+= pkg-config
TEST_DEPENDS+= tcl>=8.6:../../lang/tcl
MAKE_FLAGS+= PREFIX=${PREFIX} PKG_CONFIG=${TOOLS_PATH.pkg-config} TCLSH=${PREFIX}/bin/tclsh
TEST_TARGET= check
BUILDLINK_API_DEPENDS.curl+= curl>=7.62
.include "../../www/curl/buildlink3.mk"
.include "../../mk/bsd.pkg.mk"
