/*
 * Review-only native mount metadata layout fixture.  It is not installed
 * or used by libc, VFS, the kernel or the production message union.
 * No filesystem operation, data-transfer mechanism or protocol number
 * is implemented here.
 */
#include <sys/types.h>
#include <sys/stdint.h>

#ifndef MINIX_IPC_PAYLOAD_BYTES
#error "compile with the production IPC envelope constants"
#endif

struct mount_v1_descriptor {
	uint32_t version;
	uint32_t record_bytes;
	uint64_t reference_reserved;
	uint8_t reserved[40];
};

struct mount_v1_record {
	int32_t flags;
	uint32_t reserved;
	uint64_t devlen;
	uint64_t pathlen;
	uint64_t typelen;
	uint64_t labellen;
	uint64_t dev;
	uint64_t path;
	uint64_t type;
	uint64_t label;
};

#define AT(type, field, offset) \
    _Static_assert(__builtin_offsetof(type, field) == offset, #type "." #field)
_Static_assert(sizeof(struct mount_v1_descriptor) == MINIX_IPC_PAYLOAD_BYTES,
    "descriptor fits the production envelope");
_Static_assert(sizeof(struct mount_v1_record) == 72, "full mount metadata");
AT(struct mount_v1_descriptor, version, 0);
AT(struct mount_v1_descriptor, record_bytes, 4);
AT(struct mount_v1_descriptor, reference_reserved, 8);
AT(struct mount_v1_descriptor, reserved, 16);
AT(struct mount_v1_record, flags, 0);
AT(struct mount_v1_record, reserved, 4);
AT(struct mount_v1_record, devlen, 8);
AT(struct mount_v1_record, pathlen, 16);
AT(struct mount_v1_record, typelen, 24);
AT(struct mount_v1_record, labellen, 32);
AT(struct mount_v1_record, dev, 40);
AT(struct mount_v1_record, path, 48);
AT(struct mount_v1_record, type, 56);
AT(struct mount_v1_record, label, 64);

int
main(void)
{
	struct mount_v1_descriptor desc = {
		1, sizeof(struct mount_v1_record), 0, { 0 }
	};
	/* Opaque numeric samples only; no address is dereferenced. */
	struct mount_v1_record in = {
		-5, 0,
		UINT64_C(0x100000001), UINT64_C(0x200000002),
		UINT64_C(0x300000003), UINT64_C(0x400000004),
		UINT64_C(0x500000005), UINT64_C(0x600000006),
		UINT64_C(0x700000007), UINT64_C(0x800000008)
	};
	struct mount_v1_record out = { 0 };
	uint8_t bytes[sizeof(in)];
	const uint8_t *input = (const uint8_t *)&in;
	uint8_t *output = (uint8_t *)&out;
	unsigned int i;

	for (i = 0; i < sizeof(bytes); i++)
		bytes[i] = input[i];
	for (i = 0; i < sizeof(bytes); i++)
		output[i] = bytes[i];

	/* Confirm independent native-width fields and x86 little-endian bytes. */
	if (out.flags != in.flags || out.reserved != 0 ||
	    out.devlen != in.devlen || out.pathlen != in.pathlen ||
	    out.typelen != in.typelen || out.labellen != in.labellen ||
	    out.dev != in.dev || out.path != in.path ||
	    out.type != in.type || out.label != in.label)
		return 1;
	for (i = 0; i < 8; i++) {
		if (bytes[8 + 8 * i] != i + 1 ||
		    bytes[12 + 8 * i] != i + 1)
			return 2;
	}
	if (desc.version != 1 || desc.record_bytes != sizeof(in) ||
	    desc.reference_reserved != 0)
		return 3;
	for (i = 0; i < sizeof(desc.reserved); i++)
		if (desc.reserved[i] != 0)
			return 4;
	return 0;
}
