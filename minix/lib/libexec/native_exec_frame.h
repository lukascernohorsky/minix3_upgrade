#ifndef MINIX_LIBEXEC_NATIVE_EXEC_FRAME_H
#define MINIX_LIBEXEC_NATIVE_EXEC_FRAME_H

#include <lib.h>
#include <sys/exec.h>
#include <sys/exec_elf.h>
#include <minix/com.h>
#include <minix/const.h>
#include <limits.h>
#include <string.h>

/* Internal native LP64 static frame validation. Addresses in the
 * copied frame describe the target stack, never server pointers. */
static inline int
libexec_native_validate_frame(const char *bytes, size_t size, vir_bytes psaddr,
    vir_bytes stack_low, vir_bytes stack_high)
{
    if (stack_low>=stack_high || !bytes || size<3*sizeof(vir_bytes)+sizeof(struct ps_strings) ||
        size>ARG_MAX || (size&15) || size>stack_high-stack_low)
        return EINVAL;
    vir_bytes sp=stack_high-size;
    if (psaddr<sp || psaddr>stack_high-sizeof(struct ps_strings) ||
        (psaddr&(sizeof(vir_bytes)-1))) return EINVAL;
    size_t ps_off=psaddr-sp;
    struct ps_strings ps;
    memcpy(&ps,bytes+ps_off,sizeof(ps));
    if (ps.ps_nargvstr<0 || ps.ps_nenvstr<0) return EINVAL;
    size_t argc=(size_t)ps.ps_nargvstr, envc=(size_t)ps.ps_nenvstr;
    if (ps_off<3*sizeof(vir_bytes) ||
        argc>ps_off/sizeof(vir_bytes)-3 ||
        envc>ps_off/sizeof(vir_bytes)-3-argc) return EINVAL;
    size_t words=argc+envc+3, vec_bytes=words*sizeof(vir_bytes);
    const size_t reserved=PMEF_AUXVECTORS*sizeof(AuxInfo)+PMEF_EXECNAMELEN1;
    if (reserved>ps_off-vec_bytes ||
        (vir_bytes)ps.ps_argvstr!=sp+sizeof(vir_bytes) ||
        (vir_bytes)ps.ps_envstr!=sp+(argc+2)*sizeof(vir_bytes)) return EINVAL;
    vir_bytes word;
    memcpy(&word,bytes,sizeof(word));
    if (word!=argc) return EINVAL;
    for (size_t i=1;i<words;++i) {
        memcpy(&word,bytes+i*sizeof(word),sizeof(word));
        if (i==argc+1 || i==words-1) {
            if (word) return EINVAL;
        } else {
            if (word<sp+vec_bytes+reserved || word>=psaddr ||
                !memchr(bytes+(word-sp),0,(size_t)(psaddr-word))) return EINVAL;
        }
    }
    for (size_t i=vec_bytes;i<vec_bytes+reserved;++i)
        if (bytes[i]) return EINVAL;
    return OK;
}

#endif
