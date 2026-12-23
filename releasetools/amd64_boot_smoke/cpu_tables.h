#ifndef MINIX_AMD64_SMOKE_CPU_TABLES_H
#define MINIX_AMD64_SMOKE_CPU_TABLES_H

/* One ring-0, local software interrupt in the isolated QEMU fixture. */
#include "bootstrap_tables.h"
#define SMOKE_LOCAL_VECTOR 0xf1
#define SMOKE_INTERRUPT_COOKIE 0x4d494e4958494e54
#ifndef __ASSEMBLER__
#include <stdint.h>
#include "payload_contract.h"

int smoke_prepare_cpu_tables(uint64_t area, uint64_t code, uint64_t handler);
void smoke_install_cpu_tables(const struct amd64_table_pointer *, const struct amd64_table_pointer *);
__attribute__((visibility("hidden"))) void smoke_local_interrupt(void);
#endif
#endif
