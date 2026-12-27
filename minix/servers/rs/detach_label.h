#ifndef MINIX_RS_DETACH_LABEL_H
#define MINIX_RS_DETACH_LABEL_H

#include <stddef.h>
#include <stdio.h>
#include <string.h>
#include <minix/type.h>
#include <minix/rs.h>

/* The numeric identifier and separator must fit intact. Only the original
 * human-readable label may be shortened; do not silently reuse a truncated
 * identifier at the end of the counter's namespace. */
static inline int
rs_detach_label_format(char out[RS_MAX_LABEL_LEN], unsigned long counter,
    const char *label)
{
    char prefix[3*sizeof(counter)+2];
    if (!counter) return -1;
    int n=snprintf(prefix,sizeof(prefix),"%lu.",counter);
    if (n<0 || (size_t)n>=sizeof(prefix) || (size_t)n>=RS_MAX_LABEL_LEN)
        return -1;
    size_t tail=0, room=RS_MAX_LABEL_LEN-1-(size_t)n;
    while (tail<room && label[tail]) ++tail;
    memcpy(out,prefix,(size_t)n);
    memcpy(out+n,label,tail);
    out[n+tail]='\0';
    return 0;
}
#endif
