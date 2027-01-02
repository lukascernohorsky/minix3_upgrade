/* SPDX-License-Identifier: BSD-2-Clause
 * Exact phases and caller-designated buffers of a named PMGETPARAM.
 * This is a structure/length check only: ordinary PM IPC identity,
 * kernel-call authorization, endpoint and mapped-range checks remain
 * mandatory in the caller, including at the actual copy entry.
 */
#ifndef NATIVE_BOOT_PARAM_IO_H
#define NATIVE_BOOT_PARAM_IO_H

#include <stddef.h>
#include <stdint.h>

enum amd64_param_phase {
    AMD64_PARAM_IDLE, AMD64_PARAM_DESCRIPTOR, AMD64_PARAM_KEY, AMD64_PARAM_RESULT
};
struct amd64_param_scope {
    int32_t owner;
    enum amd64_param_phase phase;
    uintptr_t descriptor, key, value;
    size_t keylen, valuecap;
};
static inline void
amd64_param_clear(struct amd64_param_scope *s)
{
    *s=(struct amd64_param_scope){
        .owner=0, .phase=AMD64_PARAM_IDLE, .descriptor=0, .key=0,
        .value=0, .keylen=0, .valuecap=0
    };
}
static inline void
amd64_param_begin(struct amd64_param_scope *s, int32_t owner, uintptr_t descriptor)
{
    amd64_param_clear(s);
    if (!descriptor) return;
    s->owner=owner;
    s->descriptor=descriptor;
    s->phase=AMD64_PARAM_DESCRIPTOR;
}
static inline int
amd64_param_matches(const struct amd64_param_scope *s, int32_t owner,
    int input, uintptr_t user_addr, size_t bytes, size_t descriptor_size)
{
    if (s->owner!=owner || !bytes || !user_addr) return 0;
    switch(s->phase) {
    case AMD64_PARAM_DESCRIPTOR:
        return input && user_addr==s->descriptor && bytes==descriptor_size;
    case AMD64_PARAM_KEY:
        return input && user_addr==s->key && bytes==s->keylen;
    case AMD64_PARAM_RESULT:
        return !input && user_addr==s->value && bytes<=s->valuecap;
    default: return 0;
    }
}
/* Call only after the actual descriptor copy succeeded. The named
 * request does not admit the legacy all-parameters (keylen == 0) path. */
static inline void
amd64_param_descriptor_done(struct amd64_param_scope *s, uintptr_t key,
    size_t keylen, uintptr_t value, size_t valuecap, size_t maxkey, size_t maxvalue)
{
    if (s->phase!=AMD64_PARAM_DESCRIPTOR || !key || !keylen ||
        keylen>maxkey || !value || !valuecap || !maxvalue) {
        amd64_param_clear(s);
        return;
    }
    s->key=key;
    s->keylen=keylen;
    s->value=value;
    s->valuecap=valuecap<maxvalue ? valuecap : maxvalue;
    s->phase=AMD64_PARAM_KEY;
}
static inline void
amd64_param_key_done(struct amd64_param_scope *s)
{
    if (s->phase==AMD64_PARAM_KEY) s->phase=AMD64_PARAM_RESULT;
    else amd64_param_clear(s);
}
#endif
