/* Native-width counterpart of i386/get_bp.S (Philip Homburg, 1992). */
#include <machine/asm.h>

ENTRY(get_bp)
	movq	%rbp, %rax
	ret
END(get_bp)

.section .note.GNU-stack,"",@progbits
