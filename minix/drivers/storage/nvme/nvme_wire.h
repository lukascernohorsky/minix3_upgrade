#ifndef MINIX_NVME_WIRE_H
#define MINIX_NVME_WIRE_H

#include <stdint.h>
#include <stddef.h>
#include <string.h>
#include <errno.h>

/* Stage 0: wire helpers only. The eventual service must own the DMA mappings
 * and synchronize queues before reading/writing these byte arrays. */
#define MINIX_NVME_ID_SIZE 4096
#define MINIX_NVME_SQE_SIZE 64
#define MINIX_NVME_CQE_SIZE 16
#define MINIX_NVME_SECTOR_SIZE 512

static inline uint64_t
nvme_wire_get(const uint8_t *p, unsigned n)
{
    uint64_t v = 0;
    unsigned i;
    for (i = 0; i < n; i++) v |= (uint64_t)p[i] << (8 * i);
    return v;
}

static inline void
nvme_wire_put(uint8_t *p, uint64_t v, unsigned n)
{
    unsigned i;
    for (i = 0; i < n; i++) p[i] = (uint8_t)(v >> (8 * i));
}

/* Initial blockdriver support is restricted to 512-byte logical sectors
 * without metadata or protection information; fail closed on other formats. */
static inline int
nvme_namespace_geometry(const uint8_t *id, size_t len, uint64_t *blocks,
    uint64_t *bytes)
{
    uint64_t nsze, ncap;
    unsigned fmt, off;
    if (len != MINIX_NVME_ID_SIZE) return EINVAL;
    nsze = nvme_wire_get(id, 8);
    ncap = nvme_wire_get(id + 8, 8);
    if (!nsze || !ncap || ncap > nsze) return EINVAL;
    if (id[25] > 15 || (id[26] & 0xe0)) return ENOTSUP;
    fmt = id[26] & 0xf;
    if (fmt > id[25]) return EINVAL;
    off = 128 + 4 * fmt;
    if (nvme_wire_get(id + off, 2) != 0 || (id[29] & 7) ||
        id[off + 2] != 9) return ENOTSUP;
    if (nsze > UINT64_MAX / MINIX_NVME_SECTOR_SIZE) return EOVERFLOW;
    *blocks = nsze;
    *bytes = nsze * MINIX_NVME_SECTOR_SIZE;
    return 0;
}

/* PRPs are service-owned DMA addresses (never user pointers). The caller
 * validates allocation size, chooses PRP lists, observes MDTS, and performs
 * synchronization before submission. This helper never touches hardware. */
static inline int
nvme_build_rw(uint8_t cmd[MINIX_NVME_SQE_SIZE], int write,
    uint16_t cid, uint32_t nsid, uint64_t nsze, uint64_t slba,
    uint32_t count, uint64_t prp1, uint64_t prp2)
{
    if ((write != 0 && write != 1) || !nsid || nsid == UINT32_MAX ||
        !count || count > 65536U || slba >= nsze ||
        count > nsze - slba || !prp1 || (prp1 & 3) || (prp2 & 3))
        return EINVAL;
    memset(cmd, 0, MINIX_NVME_SQE_SIZE);
    cmd[0] = write ? 1 : 2;
    nvme_wire_put(cmd + 2, cid, 2);
    nvme_wire_put(cmd + 4, nsid, 4);
    nvme_wire_put(cmd + 24, prp1, 8);
    nvme_wire_put(cmd + 32, prp2, 8);
    nvme_wire_put(cmd + 40, slba, 8);
    nvme_wire_put(cmd + 48, count - 1, 2);
    return 0;
}

/* Called on a synchronized CQ snapshot. Do not complete a request based
 * solely on its phase; a mismatched queue/CID demands recovery. */
static inline int
nvme_completion_status(const uint8_t cqe[MINIX_NVME_CQE_SIZE],
    unsigned phase, uint16_t sqid, uint16_t cid)
{
    unsigned status = (unsigned)nvme_wire_get(cqe + 14, 2);
    if (phase > 1) return EINVAL;
    if ((status & 1) != phase) return EAGAIN;
    if (nvme_wire_get(cqe + 10, 2) != sqid ||
        nvme_wire_get(cqe + 12, 2) != cid) return EPROTO;
    if (status & 0xffe) return EIO;
    return 0;
}
#endif
