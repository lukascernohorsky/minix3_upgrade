#ifndef _MINIX_IPC_PAYLOAD_H
#define _MINIX_IPC_PAYLOAD_H

#include <sys/stdint.h>
#include <minix/ipc_wire.h>

/* Fixed-width payloads shared by all native data models. */
typedef struct {
	uint8_t data[MINIX_IPC_PAYLOAD_BYTES];
} mess_u8;
_ASSERT_MSG_SIZE(mess_u8);

typedef struct {
	uint16_t data[MINIX_IPC_PAYLOAD_BYTES / sizeof(uint16_t)];
} mess_u16;
_ASSERT_MSG_SIZE(mess_u16);

typedef struct {
	uint32_t data[MINIX_IPC_PAYLOAD_BYTES / sizeof(uint32_t)];
} mess_u32;
_ASSERT_MSG_SIZE(mess_u32);

typedef struct {
	uint64_t data[MINIX_IPC_PAYLOAD_BYTES / sizeof(uint64_t)];
} mess_u64;
_ASSERT_MSG_SIZE(mess_u64);

#endif /* _MINIX_IPC_PAYLOAD_H */
