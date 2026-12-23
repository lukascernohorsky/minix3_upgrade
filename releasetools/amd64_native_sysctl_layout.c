/*
 * Review-only system information metadata layout.  Not installed,
 * included by a real sender/receiver, or in the production IPC union.
 * No query, update, dereference or data transfer is performed.
 */
#include <sys/types.h>
#include <sys/stdint.h>

#if !defined(MINIX_IPC_PAYLOAD_BYTES) || !defined(CTL_SHORTNAME)
#error "compile with actual IPC envelope and short-name constants"
#endif

struct sysctl_v1_descriptor {
	uint32_t version;
	uint32_t record_bytes;
	uint64_t reference_reserved;
	uint8_t reserved[40];
};

struct sysctl_v1_record {
	uint64_t oldp;
	uint64_t oldlen;
	uint64_t newp;
	uint64_t newlen;
	uint64_t namep;
	uint32_t namelen;
	int32_t name[CTL_SHORTNAME];
	uint32_t reserved;
};

#define AT(type, field, offset) \
    _Static_assert(__builtin_offsetof(type, field) == offset, #type "." #field)
_Static_assert(CTL_SHORTNAME == 8, "existing inline name count");
_Static_assert(sizeof(struct sysctl_v1_descriptor) == MINIX_IPC_PAYLOAD_BYTES,
    "descriptor fits the production envelope");
_Static_assert(sizeof(struct sysctl_v1_record) == 80, "full sysctl metadata");
AT(struct sysctl_v1_descriptor, version, 0);
AT(struct sysctl_v1_descriptor, record_bytes, 4);
AT(struct sysctl_v1_descriptor, reference_reserved, 8);
AT(struct sysctl_v1_descriptor, reserved, 16);
AT(struct sysctl_v1_record, oldp, 0);
AT(struct sysctl_v1_record, oldlen, 8);
AT(struct sysctl_v1_record, newp, 16);
AT(struct sysctl_v1_record, newlen, 24);
AT(struct sysctl_v1_record, namep, 32);
AT(struct sysctl_v1_record, namelen, 40);
AT(struct sysctl_v1_record, name, 44);
AT(struct sysctl_v1_record, reserved, 76);

int
main(void)
{
	struct sysctl_v1_descriptor desc = {
		1, sizeof(struct sysctl_v1_record), 0, { 0 }
	};
	/* Opaque numeric samples only; no address is dereferenced. */
	struct sysctl_v1_record in = {
		UINT64_C(0x100000001), UINT64_C(0x200000002),
		UINT64_C(0x300000003), UINT64_C(0x400000004),
		UINT64_C(0x500000005), CTL_SHORTNAME,
		{ -7, 11, 0, -30, 50, 60, 70, 80 }, 0
	};
	struct sysctl_v1_record out = { 0 };
	uint8_t bytes[sizeof(in)];
	const uint8_t *input = (const uint8_t *)&in;
	uint8_t *output = (uint8_t *)&out;
	unsigned int i;

	for (i = 0; i < sizeof(bytes); i++)
		bytes[i] = input[i];
	for (i = 0; i < sizeof(bytes); i++)
		output[i] = bytes[i];

	if (out.oldp != in.oldp || out.oldlen != in.oldlen ||
	    out.newp != in.newp || out.newlen != in.newlen ||
	    out.namep != in.namep || out.namelen != in.namelen ||
	    out.reserved != 0)
		return 1;
	for (i = 0; i < 5; i++)
		if (bytes[8 * i] != i + 1 || bytes[4 + 8 * i] != i + 1)
			return 2;
	for (i = 0; i < sizeof(in.name) / sizeof(in.name[0]); i++)
		if (out.name[i] != in.name[i])
			return 3;
	if (desc.version != 1 || desc.record_bytes != sizeof(in) ||
	    desc.reference_reserved != 0)
		return 4;
	for (i = 0; i < sizeof(desc.reserved); i++)
		if (desc.reserved[i] != 0)
			return 5;
	return 0;
}
