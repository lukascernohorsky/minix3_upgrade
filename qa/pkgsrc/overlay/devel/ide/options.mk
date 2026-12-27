PKG_OPTIONS_VAR= PKG_OPTIONS.ide
PKG_SUPPORTED_OPTIONS= ai
PKG_SUGGESTED_OPTIONS=
.include "../../mk/bsd.options.mk"
.if !empty(PKG_OPTIONS:Mai)
IDE_AI_ARGS= --enable-ai --with-libai=${BUILDLINK_PREFIX.libai:Q}
.include "../../devel/libai/buildlink3.mk"
.include "../../www/curl/buildlink3.mk"
.else
IDE_AI_ARGS= --disable-ai
.endif
