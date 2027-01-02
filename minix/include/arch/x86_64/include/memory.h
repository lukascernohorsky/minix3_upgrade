#ifndef _MINIX_AMD64_MEMORY_H_
#define _MINIX_AMD64_MEMORY_H_

/* Traditional PC I/O and low physical address landmarks. The firmware
 * memory map, CPUID physical-address width, and kernel reservations decide
 * which memory is usable. These descriptive constants do not confer access
 * or imply that legacy BIOS services are available on a UEFI-only machine.
 * In particular, do not export the i386 EXTENDED_MEM_END = UINT32_MAX:
 * native physical-address limits are determined at runtime. */
#define IO_MEMORY_BEGIN           0x0000
#define IO_MEMORY_END             0xFFFF

#define BASE_MEM_BEGIN            0x000000
#define BASE_MEM_TOP              0x090000
#define BASE_MEM_END              0x09FFFF
#define UPPER_MEM_BEGIN           0x0A0000
#define UPPER_MEM_END             0x0FFFFF
#define HIGH_MEM_BEGIN            0x100000
#define HIGH_MEM_END              0x10FFEF
#define EXTENDED_MEM_BEGIN        0x100000

#define BIOS_MEM_BEGIN            0x00000
#define BIOS_MEM_END              0x004FF
#define BIOS_IVT_BEGIN            0x00000
#define BIOS_IVT_END              0x003FF
#define BIOS_DATA_BEGIN           0x00400
#define BIOS_DATA_END             0x004FF

#define UMA_VIDEO_RAM_BEGIN       0xA0000
#define UMA_VIDEO_RAM_END         0xBFFFF
#define UMA_GRAPHICS_RAM_BEGIN    0xA0000
#define UMA_GRAPHICS_RAM_END      0xAFFFF
#define UMA_MONO_TEXT_BEGIN       0xB0000
#define UMA_MONO_TEXT_END         0xB7FFF
#define UMA_COLOR_TEXT_BEGIN      0xB8000
#define UMA_COLOR_TEXT_END        0xBFFFF

#define UMA_ADAPTER_BIOS_BEGIN    0xC0000
#define UMA_ADAPTER_BIOS_END      0xDFFFF
#define UMA_VIDEO_BIOS_BEGIN      0xC0000
#define UMA_VIDEO_BIOS_END        0xC7FFF
#define UMA_IDE_HD_BIOS_BEGIN     0xC8000
#define UMA_IDE_HD_BIOS_END       0xCBFFF
#define UMA_MB_BIOS_BEGIN         0xE0000
#define UMA_MB_BIOS_END           0xFFFFF
#define UMA_PNP_ESCD_BIOS_BEGIN    0xE0000
#define UMA_PNP_ESCD_BIOS_END      0xEFFFF
#define UMA_SYSTEM_BIOS_BEGIN     0xF0000
#define UMA_SYSTEM_BIOS_END       0xFFFFF

#endif
