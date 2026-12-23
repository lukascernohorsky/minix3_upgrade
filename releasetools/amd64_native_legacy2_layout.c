/*
 * Review-only legacy generic IPC type 2 data shape. Not installed or
 * used by any producer, consumer, kernel or production message union.
 * No operation, transfer, signal delivery or authority is implemented.
 */
#include <sys/types.h>
#include <sys/stdint.h>
#include <sys/sigtypes.h>

#ifndef MINIX_IPC_PAYLOAD_BYTES
#error "compile with the production IPC envelope constants"
#endif

struct legacy2_v1_descriptor {
	uint32_t version;
	uint32_t record_bytes;
	uint64_t reference_reserved;
	uint8_t reserved[40];
};

struct legacy2_v1_record {
	int64_t m2ll1;
	int64_t m2l1;
	int64_t m2l2;
	uint64_t m2p1;
	sigset_t sigset;
	int32_t m2i1;
	int32_t m2i2;
	int32_t m2i3;
	int16_t m2s1;
	uint16_t reserved;
};

#define AT(type, field, offset) \
    _Static_assert(__builtin_offsetof(type, field) == offset, #type "." #field)
_Static_assert(sizeof(sigset_t) == 16, "actual signal-set storage width");
_Static_assert(sizeof(struct legacy2_v1_descriptor) == MINIX_IPC_PAYLOAD_BYTES,
    "descriptor fits the production envelope");
_Static_assert(sizeof(struct legacy2_v1_record) == 64, "full legacy type 2");
AT(struct legacy2_v1_descriptor, version, 0);
AT(struct legacy2_v1_descriptor, record_bytes, 4);
AT(struct legacy2_v1_descriptor, reference_reserved, 8);
AT(struct legacy2_v1_descriptor, reserved, 16);
AT(struct legacy2_v1_record, m2ll1, 0);
AT(struct legacy2_v1_record, m2l1, 8);
AT(struct legacy2_v1_record, m2l2, 16);
AT(struct legacy2_v1_record, m2p1, 24);
AT(struct legacy2_v1_record, sigset, 32);
AT(struct legacy2_v1_record, m2i1, 48);
AT(struct legacy2_v1_record, m2i2, 52);
AT(struct legacy2_v1_record, m2i3, 56);
AT(struct legacy2_v1_record, m2s1, 60);
AT(struct legacy2_v1_record, reserved, 62);

int
main(void)
{
	struct legacy2_v1_descriptor desc = {
		1, sizeof(struct legacy2_v1_record), 0, { 0 }
	};
	/* Numeric samples; no pointer is dereferenced or signal set used. */
	struct legacy2_v1_record in = {
		INT64_C(0x1020304050607080),
		-INT64_C(0x100000001), INT64_C(0x200000002),
		UINT64_C(0x8877665544332211),
		{ { 0 } }, -51, 72, -93, -1234, 0
	};
	struct legacy2_v1_record out = { 0 };
	uint8_t bytes[sizeof(in)];
	const uint8_t *input = (const uint8_t *)&in;
	uint8_t *output = (uint8_t *)&out;
	uint8_t *sig_in = (uint8_t *)&in.sigset;
	const uint8_t *sig_out = (const uint8_t *)&out.sigset;
	unsigned int i;

	for (i = 0; i < sizeof(in.sigset); i++)
		sig_in[i] = (uint8_t)(i * 13U);
	for (i = 0; i < sizeof(bytes); i++)
		bytes[i] = input[i];
	for (i = 0; i < sizeof(bytes); i++)
		output[i] = bytes[i];

	if (out.m2ll1 != in.m2ll1 || out.m2l1 != in.m2l1 ||
	    out.m2l2 != in.m2l2 || out.m2p1 != in.m2p1 ||
	    out.m2i1 != in.m2i1 || out.m2i2 != in.m2i2 ||
	    out.m2i3 != in.m2i3 || out.m2s1 != in.m2s1 ||
	    out.reserved != 0)
		return 1;
	if (bytes[0] != 0x80 || bytes[7] != 0x10 ||
	    bytes[16] != 2 || bytes[20] != 2 ||
	    bytes[24] != 0x11 || bytes[31] != 0x88)
		return 2;
	for (i = 0; i < sizeof(in.sigset); i++)
		if (sig_out[i] != sig_in[i])
			return 3;
	if (desc.version != 1 || desc.record_bytes != sizeof(in) ||
	    desc.reference_reserved != 0)
		return 4;
	for (i = 0; i < sizeof(desc.reserved); i++)
		if (desc.reserved[i] != 0)
			return 5;
	return 0;
}
