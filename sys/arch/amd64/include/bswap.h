#ifndef _AMD64_BSWAP_H_
#define _AMD64_BSWAP_H_

#if defined(__GNUC__)
#define __BYTE_SWAP_U16_VARIABLE __builtin_bswap16
#define __BYTE_SWAP_U32_VARIABLE __builtin_bswap32
#define __BYTE_SWAP_U64_VARIABLE __builtin_bswap64
#endif

#define __BSWAP_RENAME
#include <sys/bswap.h>
#endif
