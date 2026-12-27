BUILDLINK_TREE+= libai
.if !defined(LIBAI_BUILDLINK3_MK)
LIBAI_BUILDLINK3_MK:=
BUILDLINK_API_DEPENDS.libai+= libai>=0.1.0.20261227
BUILDLINK_PKGSRCDIR.libai?= ../../devel/libai
.include "../../www/curl/buildlink3.mk"
.endif
BUILDLINK_TREE+= -libai
