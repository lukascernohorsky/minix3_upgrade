/*
 * Link-only consumer fixture for the two portable metadata APIs.
 * Typed references exercise real public target headers and archive
 * extraction. No function is called, no entry point is supplied and
 * the resulting relocatable object must never be executed.
 */
#include "virtio_balloon_core.h"
#include "virtio_9p_core.h"

uint64_t (*const core_test_pages_to_bytes)(uint32_t) =
    virtio_balloon_pages_to_bytes;
int (*const core_test_version_request)(uint8_t *, size_t, uint32_t, size_t *) =
    virtio_9p_version_request;
