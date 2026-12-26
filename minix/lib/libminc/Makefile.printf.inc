# Shared options for the standalone formatted-output provider.
# The kernel and libminc retain their own object and link rules.
CPPFLAGS.subr_prf.c+= -Dputchar=kputc
CPPFLAGS.subr_prf.c+= -DLIBSA_PRINTF_LONGLONG_SUPPORT -DLIBSA_PRINTF_WIDTH_SUPPORT
