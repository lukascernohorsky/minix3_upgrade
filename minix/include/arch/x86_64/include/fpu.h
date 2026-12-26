#ifndef _MINIX_AMD64_FPU_H
#define _MINIX_AMD64_FPU_H

#include <sys/stdint.h>
#include <stddef.h>

/* FXSAVE64 legacy x87/SSE area: Intel SDM FXSAVE in 64-bit mode.
 * XSAVE extension state is intentionally not represented by this type. */
#define FPU_XFP_SIZE 512
#define FPU_XFP_ALIGN 16
struct xfp_save {
	uint16_t fp_control;
	uint16_t fp_status;
	uint8_t fp_tag;
	uint8_t fp_reserved0;
	uint16_t fp_opcode;
	uint64_t fp_rip;
	uint64_t fp_rdp;
	uint32_t fp_mxcsr;
	uint32_t fp_mxcsr_mask;
	uint8_t fp_st_regs[8][16];
	uint8_t fp_xmm_regs[16][16];
	uint8_t fp_reserved[96];
} __attribute__((aligned(FPU_XFP_ALIGN)));

union fpu_state_u {
	struct xfp_save xfp_regs;
} __attribute__((aligned(FPU_XFP_ALIGN)));

typedef int amd64_fxsave_size[(sizeof(struct xfp_save)==FPU_XFP_SIZE) ? 1 : -1];
typedef int amd64_fxsave_alignment[(__alignof__(struct xfp_save)==FPU_XFP_ALIGN) ? 1 : -1];
typedef int amd64_fxsave_rip[(offsetof(struct xfp_save,fp_rip)==8) ? 1 : -1];
typedef int amd64_fxsave_mxcsr[(offsetof(struct xfp_save,fp_mxcsr)==24) ? 1 : -1];
typedef int amd64_fxsave_st[(offsetof(struct xfp_save,fp_st_regs)==32) ? 1 : -1];
typedef int amd64_fxsave_xmm[(offsetof(struct xfp_save,fp_xmm_regs)==160) ? 1 : -1];

#endif /* _MINIX_AMD64_FPU_H */
