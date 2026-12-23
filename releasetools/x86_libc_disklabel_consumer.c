/*
 * Link-only fixture using the actual public libutil declaration and
 * the previously checked target metadata layout. Never executed.
 * No disk I/O, label selection or runtime installation.
 */
#include <sys/types.h>
#include <sys/disklabel.h>
#include <stddef.h>
#include <util.h>

_Static_assert(MAXPARTITIONS == 16, "partition count");
_Static_assert(sizeof(struct partition) == 16, "partition width");
_Static_assert(offsetof(struct disklabel, d_checksum) == 136, "checksum offset");
_Static_assert(offsetof(struct disklabel, d_partitions) == 148, "partition offset");
_Static_assert(offsetof(struct disklabel, d_partitions) +
    sizeof(((struct disklabel *)0)->d_partitions) == 404,
    "persistent bytes exclude trailing alignment");
_Static_assert(sizeof(struct disklabel) == (TEST_BITS == 32 ? 404 : 408),
    "native label storage");

uint16_t (*const libutil_disklabel_test_checksum)(struct disklabel *) =
    disklabel_dkcksum;
