#ifndef MINIX_AMD64_SMOKE_USER_ENTRY_H
#define MINIX_AMD64_SMOKE_USER_ENTRY_H
#define SMOKE_USER_VECTOR_FIRST 0xf2
#define SMOKE_USER_VECTOR_SECOND 0xf3
#define SMOKE_USER_STACK_COOKIE 0x13572468
#define SMOKE_USER_RETURN_COOKIE 0x24681357
#ifndef __ASSEMBLER__
#include <stdint.h>
__attribute__((visibility("hidden"))) extern const unsigned char smoke_user_start[], smoke_user_end[], smoke_user_after_first[], smoke_user_after_second[];
__attribute__((visibility("hidden"))) void smoke_user_first(void), smoke_user_second(void);
/* Only the immutable fixture runs at CPL3; state is on the bottom of its
 * dedicated, supervisor-only interrupt stack. Never invokes host code. */
int smoke_enter_user(uint64_t code, uint64_t stack_top, uint64_t kernel_top,
    uint64_t first_rip, uint64_t second_rip);
#endif
#endif
