/*
 * Review-only legacy generic IPC type 9 data shape. Not installed or
 * used by any producer, consumer, kernel or production message union.
 * No VM or other operation, transfer or authority is implemented.
 */
#include <sys/types.h>
#include <sys/stdint.h>

#ifndef MINIX_IPC_PAYLOAD_BYTES
#error "compile with the production IPC envelope constants"
#endif

struct legacy9_v1_descriptor {
	uint32_t version;
	uint32_t record_bytes;
	uint64_t reference_reserved;
	uint8_t reserved[40];
};

struct legacy9_v1_record {
	uint64_t m9ull1;
	uint64_t m9ull2;
	int64_t m9l1;
	int64_t m9l2;
	int64_t m9l3;
	int64_t m9l4;
	int64_t m9l5;
	int16_t m9s1;
	int16_t m9s2;
	int16_t m9s3;
	int16_t m9s4;
};

#define AT(type, field, offset) \
    _Static_assert(__builtin_offsetof(type, field) == offset, #type "." #field)
_Static_assert(sizeof(struct legacy9_v1_descriptor) == MINIX_IPC_PAYLOAD_BYTES,
    "descriptor fits the production envelope");
_Static_assert(sizeof(struct legacy9_v1_record) == 64, "full legacy type 9");
AT(struct legacy9_v1_descriptor, version, 0);
AT(struct legacy9_v1_descriptor, record_bytes, 4);
AT(struct legacy9_v1_descriptor, reference_reserved, 8);
AT(struct legacy9_v1_descriptor, reserved, 16);
AT(struct legacy9_v1_record, m9ull1, 0);
AT(struct legacy9_v1_record, m9ull2, 8);
AT(struct legacy9_v1_record, m9l1, 16);
AT(struct legacy9_v1_record, m9l2, 24);
AT(struct legacy9_v1_record, m9l3, 32);
AT(struct legacy9_v1_record, m9l4, 40);
AT(struct legacy9_v1_record, m9l5, 48);
AT(struct legacy9_v1_record, m9s1, 56);
AT(struct legacy9_v1_record, m9s2, 58);
AT(struct legacy9_v1_record, m9s3, 60);
AT(struct legacy9_v1_record, m9s4, 62);

int
main(void)
{
	struct legacy9_v1_descriptor desc = {
		1, sizeof(struct legacy9_v1_record), 0, { 0 }
	};
	/* Numeric samples only, not request codes or live operation parameters. */
	struct legacy9_v1_record in = {
		UINT64_C(0x1020304050607080), UINT64_C(0x8877665544332211),
		-INT64_C(0x100000001), INT64_C(0x200000002),
		-INT64_C(0x300000003), INT64_C(0x400000004),
		-INT64_C(0x500000005), -300, 400, -500, 600
	};
	struct legacy9_v1_record out = { 0 };
	uint8_t bytes[sizeof(in)];
	const uint8_t *input = (const uint8_t *)&in;
	uint8_t *output = (uint8_t *)&out;
	unsigned int i;

	for (i = 0; i < sizeof(bytes); i++)
		bytes[i] = input[i];
	for (i = 0; i < sizeof(bytes); i++)
		output[i] = bytes[i];

	if (out.m9ull1 != in.m9ull1 || out.m9ull2 != in.m9ull2 ||
	    out.m9l1 != in.m9l1 || out.m9l2 != in.m9l2 ||
	    out.m9l3 != in.m9l3 || out.m9l4 != in.m9l4 ||
	    out.m9l5 != in.m9l5 || out.m9s1 != in.m9s1 ||
	    out.m9s2 != in.m9s2 || out.m9s3 != in.m9s3 ||
	    out.m9s4 != in.m9s4)
		return 1;
	if (bytes[0] != 0x80 || bytes[7] != 0x10 ||
	    bytes[8] != 0x11 || bytes[15] != 0x88 ||
	    bytes[24] != 2 || bytes[28] != 2 ||
	    bytes[40] != 4 || bytes[44] != 4)
		return 2;
	if (desc.version != 1 || desc.record_bytes != sizeof(in) ||
	    desc.reference_reserved != 0)
		return 3;
	for (i = 0; i < sizeof(desc.reserved); i++)
		if (desc.reserved[i] != 0)
			return 4;
	return 0;
}
