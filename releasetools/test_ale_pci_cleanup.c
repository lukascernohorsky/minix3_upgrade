/* Exercise the exact production PCI-binding cleanup function with fake
 * configuration accesses and fake MMIO unmap. No device is opened. */
#include <assert.h>
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include "ale_probe.h"
#define OK 0
#define SELF 0
#include "ale-pci-registers.inc"
#define MAP_FAILED ((void *)-1)
static int devind=1, command_changed;
static void *regs=MAP_FAILED;
static uint32_t regs_size=16384;
static uint16_t original_command, current_command, sticky_mask;
static int no_read, no_read_after_write, quiesce_error, unmap_error;
static unsigned writes, reads, quiesced, unmapped;
static const struct ale_io io_template = {0};
static int ale_quiesce_fixture(const struct ale_io *io) {
    assert(io->cookie==regs); ++quiesced; return quiesce_error;
}
#define ale_quiesce ale_quiesce_fixture
static int vm_unmap_phys(int who, void *addr, uint32_t n) {
    assert(who==SELF && addr==regs && n==regs_size && quiesced==1);
    ++unmapped; return unmap_error;
}
static uint16_t pci_attr_r16(int index, int reg) {
    assert(index==devind && reg==PCI_CR); ++reads;
    if (no_read || (no_read_after_write && writes)) return UINT16_MAX;
    return current_command;
}
static void pci_attr_w16(int index, int reg, uint16_t v) {
    assert(index==devind && reg==PCI_CR && !(v&PCI_CR_MAST_EN) && (v&PCI_INTX_DISABLE));
    ++writes; current_command=(current_command&sticky_mask)|(v&~sticky_mask);
}
#include "ale-cleanup.inc"
static void reset(void) {
    command_changed=1; regs=MAP_FAILED; original_command=0; current_command=PCI_CR_MEM_EN;
    sticky_mask=0; no_read=no_read_after_write=quiesce_error=unmap_error=0;
    writes=reads=quiesced=unmapped=0;
}
int main(void) {
    reset(); original_command=PCI_CR_MEM_EN; current_command=PCI_CR_MEM_EN|PCI_CR_MAST_EN|1;
    assert(cleanup()==OK && !command_changed && current_command==(PCI_CR_MEM_EN|PCI_INTX_DISABLE|1));
    assert(writes==1 && reads==2); assert(cleanup()==OK && writes==1);
    reset(); assert(cleanup()==OK && current_command==PCI_INTX_DISABLE && !command_changed);
    reset(); sticky_mask=PCI_CR_MEM_EN;
    assert(cleanup()==EIO && command_changed && (current_command&PCI_CR_MEM_EN));
    sticky_mask=0; assert(cleanup()==OK && !command_changed && current_command==PCI_INTX_DISABLE);
    reset(); original_command=PCI_CR_MEM_EN; current_command=0; sticky_mask=PCI_CR_MEM_EN;
    assert(cleanup()==EIO && command_changed && !(current_command&PCI_CR_MEM_EN));
    sticky_mask=0; assert(cleanup()==OK && current_command==(PCI_INTX_DISABLE|PCI_CR_MEM_EN));
    reset(); current_command|=PCI_CR_MAST_EN; sticky_mask=PCI_CR_MAST_EN;
    assert(cleanup()==EIO && command_changed);
    reset(); sticky_mask=PCI_INTX_DISABLE;
    assert(cleanup()==EIO && command_changed);
    reset(); no_read=1;
    assert(cleanup()==EIO && command_changed && !writes);
    no_read=0; assert(cleanup()==OK && !command_changed);
    reset(); no_read_after_write=1;
    assert(cleanup()==EIO && command_changed && writes==1);
    no_read_after_write=0; assert(cleanup()==OK && !command_changed);
    reset(); regs=(void *)(uintptr_t)0x1000; quiesce_error=EIO;
    assert(cleanup()==EIO && quiesced==1 && unmapped==1 && regs==MAP_FAILED && !command_changed);
    reset(); regs=(void *)(uintptr_t)0x1000; unmap_error=ENOMEM;
    assert(cleanup()==ENOMEM && quiesced==1 && unmapped==1 && regs==MAP_FAILED && !command_changed);
    puts("ALE exact PCI cleanup: restore verification and retry controls passed"); return 0;
}
