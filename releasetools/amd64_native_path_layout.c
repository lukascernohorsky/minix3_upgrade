/*
 * Experimental layout fixture only.  Not installed or included by libc,
 * VFS, the kernel, or the real message union.  The runtime transport,
 * reference interpretation and protocol number are deliberately unassigned.
 */
#include <sys/types.h>
#include <sys/stdint.h>

#ifndef MINIX_IPC_PAYLOAD_BYTES
#error "compile with the production IPC envelope constants"
#endif

/*
 * Version 1 shape for design review: an out-of-line fixed-size record and
 * the existing fixed envelope.  No authority is conferred by this fixture.
 * The reference is reserved until a transport and lifetime review; never
 * dereference it.
 */
struct path_v1_descriptor {
	uint32_t version;
	uint32_t record_bytes;
	uint64_t reference_reserved;
	uint8_t reserved[40];
};

struct path_v1_record {
	uint64_t name;
	uint64_t len;
	int32_t flags;
	uint32_t mode;
	uint8_t inline_buf[40];
};

#define AT(type, field, offset) \
    _Static_assert(__builtin_offsetof(type, field) == offset, #type "." #field)
_Static_assert(sizeof(struct path_v1_descriptor) == MINIX_IPC_PAYLOAD_BYTES,
    "descriptor must fit the production envelope");
_Static_assert(sizeof(struct path_v1_record) == 64, "full path record");
AT(struct path_v1_descriptor, version, 0);
AT(struct path_v1_descriptor, record_bytes, 4);
AT(struct path_v1_descriptor, reference_reserved, 8);
AT(struct path_v1_descriptor, reserved, 16);
AT(struct path_v1_record, name, 0);
AT(struct path_v1_record, len, 8);
AT(struct path_v1_record, flags, 16);
AT(struct path_v1_record, mode, 20);
AT(struct path_v1_record, inline_buf, 24);

int
main(void)
{
	struct path_v1_descriptor desc = { 1, sizeof(struct path_v1_record), 0, { 0 } };
	struct path_v1_record in = {
		UINT64_C(0x1020304050607080),
		UINT64_C(0x0102030405060708), -7, 0755, { 0 }
	};
	struct path_v1_record out = { 0 };
	uint8_t bytes[sizeof(in)];
	const uint8_t *input = (const uint8_t *)&in;
	uint8_t *output = (uint8_t *)&out;
	unsigned int i;

	/* All 40 bytes are preserved, including zero and non-text values. */
	for (i = 0; i < sizeof(in.inline_buf); i++)
		in.inline_buf[i] = (uint8_t)(i * 7U);
	for (i = 0; i < sizeof(bytes); i++)
		bytes[i] = input[i];
	for (i = 0; i < sizeof(bytes); i++)
		output[i] = bytes[i];

	/* Fixed x86 little-endian fixture; neither native value is dereferenced. */
	if (bytes[0] != 0x80 || bytes[7] != 0x10 ||
	    bytes[8] != 0x08 || bytes[15] != 0x01 ||
	    out.name != in.name || out.len != in.len ||
	    out.flags != in.flags || out.mode != in.mode)
		return 1;
	for (i = 0; i < sizeof(in.inline_buf); i++)
		if (out.inline_buf[i] != in.inline_buf[i])
			return 2;
	if (desc.version != 1 || desc.record_bytes != sizeof(in) ||
	    desc.reference_reserved != 0)
		return 3;
	for (i = 0; i < sizeof(desc.reserved); i++)
		if (desc.reserved[i] != 0)
			return 4;
	return 0;
}
