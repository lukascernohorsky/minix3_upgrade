/* Standalone test payload, not a MINIX kernel or firmware service. */
#if !defined(__x86_64__) || !defined(__LP64__)
#error "amd64 smoke requires the native x86-64 LP64 compiler model"
#endif
#include "serial.h"
#include "payload_contract.h"

uint64_t
payload_entry(uint64_t request)
{
    if (request != SMOKE_REQUEST)
        return 0;
    if (serial_write("\r\nMINIX AMD64 ELF64 PAYLOAD: ENTRY\r\n") != 0)
        return 0;
    return SMOKE_RESPONSE;
}
