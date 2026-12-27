#ifndef MIB_WMESG_NUMERIC_H
#define MIB_WMESG_NUMERIC_H
#include <stdio.h>
#include <string.h>
/* Format a complete signed endpoint before the intentionally short
 * kinfo wait channel field is truncated. Preserve its historical
 * leading text and NUL termination. */
static inline void
mib_wmesg_numeric(char *out, size_t size, int endpoint, int ipc)
{
    char full[32];
    snprintf(full,sizeof(full),"%s%d%s",ipc ? "(" : "",endpoint,ipc ? ")" : "");
    strlcpy(out,full,size);
}
#endif
