/* Native baseline FXSAVE64 storage; not wired into the scheduler yet. */
.text
.globl minix_amd64_fxsave
.type minix_amd64_fxsave,@function
minix_amd64_fxsave:
	fxsave64 (%rdi)
	ret
.size minix_amd64_fxsave, .-minix_amd64_fxsave
.globl minix_amd64_fxrstor
.type minix_amd64_fxrstor,@function
minix_amd64_fxrstor:
	fxrstor64 (%rdi)
	ret
.size minix_amd64_fxrstor, .-minix_amd64_fxrstor
.section .note.GNU-stack,"",@progbits
