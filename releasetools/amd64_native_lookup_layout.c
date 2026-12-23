/*
 * Review-only filesystem lookup metadata layout fixture.  It is not
 * installed, used by a sender/receiver, or part of the production IPC
 * union.  No lookup, transfer, credential or grant operation is performed.
 */
#include <sys/types.h>
#include <sys/stdint.h>
#include <minix/addr_types.h>

#ifndef MINIX_IPC_PAYLOAD_BYTES
#error "compile with the production IPC envelope constants"
#endif

struct lookup_v1_descriptor {
	uint32_t version;
	uint32_t record_bytes;
	uint64_t reference_reserved;
	uint8_t reserved[40];
};

struct lookup_v1_record {
	ino_t dir_ino;
	ino_t root_ino;
	uint64_t path_len;
	uint64_t path_size;
	uint64_t ucred_size;
	uint32_t flags;
	cp_grant_id_t grant_path;
	cp_grant_id_t grant_ucred;
	uid_t uid;
	gid_t gid;
	uint8_t data[8];
	uint32_t reserved;
};

#define AT(type, field, offset) \
    _Static_assert(__builtin_offsetof(type, field) == offset, #type "." #field)
_Static_assert(sizeof(ino_t) == 8 && sizeof(cp_grant_id_t) == 4 &&
    sizeof(uid_t) == 4 && sizeof(gid_t) == 4, "actual fixed identifier widths");
_Static_assert(sizeof(struct lookup_v1_descriptor) == MINIX_IPC_PAYLOAD_BYTES,
    "descriptor fits the production envelope");
_Static_assert(sizeof(struct lookup_v1_record) == 72, "full lookup metadata");
AT(struct lookup_v1_descriptor, version, 0);
AT(struct lookup_v1_descriptor, record_bytes, 4);
AT(struct lookup_v1_descriptor, reference_reserved, 8);
AT(struct lookup_v1_descriptor, reserved, 16);
AT(struct lookup_v1_record, dir_ino, 0);
AT(struct lookup_v1_record, root_ino, 8);
AT(struct lookup_v1_record, path_len, 16);
AT(struct lookup_v1_record, path_size, 24);
AT(struct lookup_v1_record, ucred_size, 32);
AT(struct lookup_v1_record, flags, 40);
AT(struct lookup_v1_record, grant_path, 44);
AT(struct lookup_v1_record, grant_ucred, 48);
AT(struct lookup_v1_record, uid, 52);
AT(struct lookup_v1_record, gid, 56);
AT(struct lookup_v1_record, data, 60);
AT(struct lookup_v1_record, reserved, 68);

int
main(void)
{
	struct lookup_v1_descriptor desc = {
		1, sizeof(struct lookup_v1_record), 0, { 0 }
	};
	/* Numeric samples only; identifiers have no authority or transport role. */
	struct lookup_v1_record in = {
		UINT64_C(0x100000001), UINT64_C(0x200000002),
		UINT64_C(0x300000003), UINT64_C(0x400000004),
		UINT64_C(0x500000005), UINT32_C(0x11223344),
		-7, -9, 123, 456, { 0, 10, 20, 30, 40, 50, 60, 255 }, 0
	};
	struct lookup_v1_record out = { 0 };
	uint8_t bytes[sizeof(in)];
	const uint8_t *input = (const uint8_t *)&in;
	uint8_t *output = (uint8_t *)&out;
	unsigned int i;

	for (i = 0; i < sizeof(bytes); i++)
		bytes[i] = input[i];
	for (i = 0; i < sizeof(bytes); i++)
		output[i] = bytes[i];

	if (out.dir_ino != in.dir_ino || out.root_ino != in.root_ino ||
	    out.path_len != in.path_len || out.path_size != in.path_size ||
	    out.ucred_size != in.ucred_size || out.flags != in.flags ||
	    out.grant_path != in.grant_path || out.grant_ucred != in.grant_ucred ||
	    out.uid != in.uid || out.gid != in.gid || out.reserved != 0)
		return 1;
	for (i = 0; i < 5; i++)
		if (bytes[8 * i] != i + 1 || bytes[4 + 8 * i] != i + 1)
			return 2;
	for (i = 0; i < sizeof(in.data); i++)
		if (out.data[i] != in.data[i])
			return 3;
	if (desc.version != 1 || desc.record_bytes != sizeof(in) ||
	    desc.reference_reserved != 0)
		return 4;
	for (i = 0; i < sizeof(desc.reserved); i++)
		if (desc.reserved[i] != 0)
			return 5;
	return 0;
}
