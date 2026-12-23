/*
 * Review-only legacy generic IPC type 3 data shape. Not installed or
 * used by any producer, consumer, kernel or production message union.
 * No USB or other operation, transfer or dereference is performed.
 */
#include <sys/types.h>
#include <sys/stdint.h>

#ifndef MINIX_IPC_PAYLOAD_BYTES
#error "compile with the production IPC envelope constants"
#endif

struct legacy3_v1_descriptor {
	uint32_t version;
	uint32_t record_bytes;
	uint64_t reference_reserved;
	uint8_t reserved[40];
};

struct legacy3_v1_record {
	int32_t m3i1;
	int32_t m3i2;
	uint64_t m3p1;
	uint8_t m3ca1[44];
	uint32_t reserved;
};

#define AT(type, field, offset) \
    _Static_assert(__builtin_offsetof(type, field) == offset, #type "." #field)
_Static_assert(sizeof(struct legacy3_v1_descriptor) == MINIX_IPC_PAYLOAD_BYTES,
    "descriptor fits the production envelope");
_Static_assert(sizeof(struct legacy3_v1_record) == 64, "full legacy type 3");
AT(struct legacy3_v1_descriptor, version, 0);
AT(struct legacy3_v1_descriptor, record_bytes, 4);
AT(struct legacy3_v1_descriptor, reference_reserved, 8);
AT(struct legacy3_v1_descriptor, reserved, 16);
AT(struct legacy3_v1_record, m3i1, 0);
AT(struct legacy3_v1_record, m3i2, 4);
AT(struct legacy3_v1_record, m3p1, 8);
AT(struct legacy3_v1_record, m3ca1, 16);
AT(struct legacy3_v1_record, reserved, 60);

int
main(void)
{
	struct legacy3_v1_descriptor desc = {
		1, sizeof(struct legacy3_v1_record), 0, { 0 }
	};
	/* Numeric data only: pointer-width sample is never dereferenced. */
	struct legacy3_v1_record in = {
		-7, 42, UINT64_C(0x1020304050607080), { 0 }, 0
	};
	struct legacy3_v1_record out = { 0 };
	uint8_t bytes[sizeof(in)];
	const uint8_t *input = (const uint8_t *)&in;
	uint8_t *output = (uint8_t *)&out;
	unsigned int i;

	for (i = 0; i < sizeof(in.m3ca1); i++)
		in.m3ca1[i] = (uint8_t)(i * 7U);
	for (i = 0; i < sizeof(bytes); i++)
		bytes[i] = input[i];
	for (i = 0; i < sizeof(bytes); i++)
		output[i] = bytes[i];

	if (out.m3i1 != in.m3i1 || out.m3i2 != in.m3i2 ||
	    out.m3p1 != in.m3p1 || out.reserved != 0 ||
	    bytes[8] != 0x80 || bytes[15] != 0x10)
		return 1;
	for (i = 0; i < sizeof(in.m3ca1); i++)
		if (out.m3ca1[i] != in.m3ca1[i])
			return 2;
	if (desc.version != 1 || desc.record_bytes != sizeof(in) ||
	    desc.reference_reserved != 0)
		return 3;
	for (i = 0; i < sizeof(desc.reserved); i++)
		if (desc.reserved[i] != 0)
			return 4;
	return 0;
}
