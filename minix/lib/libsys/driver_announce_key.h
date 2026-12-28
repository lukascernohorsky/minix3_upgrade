#ifndef MINIX_DRIVER_ANNOUNCE_KEY_H
#define MINIX_DRIVER_ANNOUNCE_KEY_H
#include <stddef.h>
#include <string.h>
/* Both driver protocols publish literal DS keys. Reject a label that
 * cannot be represented in full rather than publishing an alias. */
static inline int
driver_announce_key(char *key, size_t key_size, const char *prefix,
    const char *label, size_t label_size)
{
    size_t plen=strlen(prefix), llen=strnlen(label,label_size);
    if (!key_size || plen>=key_size || llen==label_size ||
        llen>=key_size-plen) return -1;
    memcpy(key,prefix,plen);
    memcpy(key+plen,label,llen+1);
    return 0;
}
#endif
