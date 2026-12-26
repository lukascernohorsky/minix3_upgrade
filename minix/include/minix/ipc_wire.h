#ifndef _MINIX_IPC_WIRE_H
#define _MINIX_IPC_WIRE_H

/* Architecture-independent IPC operations, envelope and status bits.
 * This header provides no machine trap or register convention. */

 /* System call numbers that are passed when trapping to the kernel. */
#define SEND		   1	/* blocking send */
#define RECEIVE		   2	/* blocking receive */
#define SENDREC	 	   3  	/* SEND + RECEIVE */
#define NOTIFY		   4	/* asynchronous notify */
#define SENDNB             5    /* nonblocking send */
#define MINIX_KERNINFO     6    /* request kernel info structure */
#define SENDA		   16	/* asynchronous send */
#define IPCNO_HIGHEST	SENDA
/* The transport envelope is independent of CPU register or pointer width.
 * Future native 64-bit payload variants must respect these limits; do not
 * relax the existing i386 layout to make an LP64 build compile.
 */
#define MINIX_IPC_MESSAGE_BYTES 64
#define MINIX_IPC_HEADER_BYTES 8
#define MINIX_IPC_PAYLOAD_BYTES (MINIX_IPC_MESSAGE_BYTES - MINIX_IPC_HEADER_BYTES)

/* Check that the message payload type doesn't grow past the maximum IPC payload size.
 * This is a compile time check. */
#define _ASSERT_MSG_SIZE(msg_type) \
    typedef int _ASSERT_##msg_type[/* CONSTCOND */sizeof(msg_type) == MINIX_IPC_PAYLOAD_BYTES ? 1 : -1]

/* Macros for IPC status code manipulation. */
#define IPC_STATUS_CALL_SHIFT	0
#define IPC_STATUS_CALL_MASK	0x3F
#define IPC_STATUS_CALL(status)	\
	(((status) >> IPC_STATUS_CALL_SHIFT) & IPC_STATUS_CALL_MASK)
#define IPC_STATUS_CALL_TO(call) \
	(((call) & IPC_STATUS_CALL_MASK) << IPC_STATUS_CALL_SHIFT)

#define IPC_FLG_MSG_FROM_KERNEL	1 /* this message originated in the kernel on
				     behalf of a process, this is a trusted
				     message, never reply to the sender
				 */
#define IPC_STATUS_FLAGS_SHIFT	16
#define IPC_STATUS_FLAGS(flgs)	((flgs) << IPC_STATUS_FLAGS_SHIFT)
#define IPC_STATUS_FLAGS_TEST(status, flgs)	\
		(((status) >> IPC_STATUS_FLAGS_SHIFT) & (flgs))
#endif /* _MINIX_IPC_WIRE_H */
