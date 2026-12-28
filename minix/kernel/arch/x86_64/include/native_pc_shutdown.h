#ifndef MINIX_AMD64_NATIVE_PC_SHUTDOWN_H
#define MINIX_AMD64_NATIVE_PC_SHUTDOWN_H

#include <stdint.h>

enum amd64_shutdown_mode {
    AMD64_SHUTDOWN_RESET, AMD64_SHUTDOWN_HALT, AMD64_SHUTDOWN_POWEROFF
};

/* The normal PC compatibility sequence uses native port I/O; callbacks
 * isolate its ordering from the hardware for deterministic host tests. */
struct amd64_shutdown_io {
    uint8_t (*read)(void *, uint16_t);
    void (*write)(void *, uint16_t, uint8_t);
    void (*delay)(void *, unsigned);
    void *arg;
};

enum amd64_shutdown_mode amd64_pc_shutdown_mode(int, int);
void amd64_pc_reset_attempts(const struct amd64_shutdown_io *);
void amd64_pc_poweroff_attempt(const struct amd64_shutdown_io *);

#endif
