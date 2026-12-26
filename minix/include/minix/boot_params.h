#ifndef _MINIX_BOOT_PARAMS_H
#define _MINIX_BOOT_PARAMS_H 1

/* GET_MONPARAMS copies the fixed-size boot parameter buffer. */
#define MINIX_BOOT_PARAM_BUF_SIZE 1024

#if defined(MULTIBOOT_PARAM_BUF_SIZE) && \
    MULTIBOOT_PARAM_BUF_SIZE != MINIX_BOOT_PARAM_BUF_SIZE
#error Legacy boot parameter buffer size disagrees with GET_MONPARAMS
#endif

#endif /* _MINIX_BOOT_PARAMS_H */
