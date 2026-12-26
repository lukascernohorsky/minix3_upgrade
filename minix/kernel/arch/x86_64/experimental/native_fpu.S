/* Native baseline FXSAVE64 storage; not wired into the scheduler yet.
 * Native LLVM 3.x's integrated assembler does not recognize the explicit
 * fxsave64/fxrstor64 mnemonics. Encode REX.W + 0F AE /0 or /1 for (%rdi)
 * exactly, not the legacy 32-bit pointer-layout form. The production
 * test independently checks the instruction bytes for both compilers. */
.text
.globl minix_amd64_fxsave
.type minix_amd64_fxsave,@function
minix_amd64_fxsave:
	.byte 0x48, 0x0f, 0xae, 0x07 /* fxsave64 (%rdi) */
	ret
.size minix_amd64_fxsave, .-minix_amd64_fxsave
.globl minix_amd64_fxrstor
.type minix_amd64_fxrstor,@function
minix_amd64_fxrstor:
	.byte 0x48, 0x0f, 0xae, 0x0f /* fxrstor64 (%rdi) */
	ret
.size minix_amd64_fxrstor, .-minix_amd64_fxrstor
.section .note.GNU-stack,"",@progbits
