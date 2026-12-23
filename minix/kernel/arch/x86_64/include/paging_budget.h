#ifndef MINIX_AMD64_PAGING_BUDGET_H
#define MINIX_AMD64_PAGING_BUDGET_H

#include <stdint.h>

/* Number of four-level table pages for one aligned lower-half page and
 * one aligned contiguous half-open lower-half page range, including the root.
 * This is integer metadata only: zero means an invalid range.
 * It neither allocates nor installs any table. */
uint32_t amd64_paging_table_budget(uint64_t code, uint64_t data, uint64_t data_end);

#endif
