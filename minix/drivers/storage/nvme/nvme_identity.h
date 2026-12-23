#ifndef MINIX_NVME_IDENTITY_H
#define MINIX_NVME_IDENTITY_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define NVME_IDENTITY_SERIAL_LEN 20U
#define NVME_IDENTITY_MODEL_LEN 40U
#define NVME_IDENTITY_FIRMWARE_LEN 8U

/* Plain diagnostic metadata; this structure is not an on-wire or IPC ABI. */
struct nvme_controller_identity {
    uint16_t vendor_id, subsystem_vendor_id, controller_id;
    uint32_t version;
    char serial[NVME_IDENTITY_SERIAL_LEN + 1U];
    char model[NVME_IDENTITY_MODEL_LEN + 1U];
    char firmware[NVME_IDENTITY_FIRMWARE_LEN + 1U];
};

/* Interpret an independently obtained, complete CPU-owned identity page.
 * On false the caller's prior result is preserved. No device I/O. */
bool nvme_identity_controller(const uint8_t *page, size_t length,
    struct nvme_controller_identity *identity);

#endif
