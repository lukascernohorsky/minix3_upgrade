#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "nvme_identity.h"
#include "nvme_wire.h"

static void
space_field(uint8_t *field, size_t width, const char *text)
{
    size_t len = strlen(text);
    assert(len <= width);
    memset(field, ' ', width);
    memcpy(field, text, len);
}

int
main(void)
{
    /* Local synthetic controller metadata, not a physical disk or command. */
    uint8_t page[MINIX_NVME_ID_SIZE] = {0};
    struct nvme_controller_identity identity;

    nvme_wire_put(page, 0x1234, 2);
    nvme_wire_put(page + 2, 0x5678, 2);
    nvme_wire_put(page + 78, 0x12, 2);
    nvme_wire_put(page + 80, 0x00010300, 4);
    space_field(page + 4, NVME_IDENTITY_SERIAL_LEN, "TEST 0001");
    space_field(page + 24, NVME_IDENTITY_MODEL_LEN, "Example NVMe Disk");
    space_field(page + 64, NVME_IDENTITY_FIRMWARE_LEN, "1.2.3");

    assert(nvme_identity_controller(page, sizeof(page), &identity));
    assert(identity.vendor_id == 0x1234 && identity.subsystem_vendor_id == 0x5678);
    assert(identity.controller_id == 0x12 && identity.version == 0x00010300);
    assert(strcmp(identity.serial, "TEST 0001") == 0);
    assert(strcmp(identity.model, "Example NVMe Disk") == 0);
    assert(strcmp(identity.firmware, "1.2.3") == 0);

    /* A fully populated field has room for a local terminator. */
    space_field(page + 4, NVME_IDENTITY_SERIAL_LEN, "01234567890123456789");
    space_field(page + 24, NVME_IDENTITY_MODEL_LEN,
        "0123456789012345678901234567890123456789");
    space_field(page + 64, NVME_IDENTITY_FIRMWARE_LEN, "12345678");
    assert(nvme_identity_controller(page, sizeof(page), &identity));
    assert(strlen(identity.serial) == NVME_IDENTITY_SERIAL_LEN);
    assert(strlen(identity.model) == NVME_IDENTITY_MODEL_LEN);
    assert(strlen(identity.firmware) == NVME_IDENTITY_FIRMWARE_LEN);

    /* Ordinary zero-padded and all-space identity fields. */
    memset(page + 4, 0, NVME_IDENTITY_SERIAL_LEN);
    memcpy(page + 4, "TEST", 4);
    memset(page + 24, ' ', NVME_IDENTITY_MODEL_LEN);
    assert(nvme_identity_controller(page, sizeof(page), &identity));
    assert(strcmp(identity.serial, "TEST") == 0 && identity.model[0] == '\0');
    assert(strcmp(identity.firmware, "12345678") == 0);

    puts("NVMe CPU-owned controller identity metadata passed");
    return 0;
}
