#include "native_loader.h"
#include "serial.h"
static volatile uint64_t data=0x5abc;
static volatile uint64_t zero[1024];
void amd64_native_kernel_entry(const struct amd64_native_handoff *h,unsigned char *state)
{
    uint64_t cr3,sp;
    __asm__ volatile("mov %%cr3,%0; mov %%rsp,%1":"=r"(cr3),"=r"(sp));
    serial_write("NATIVE: HIGH HALF ENTRY\r\n");
    if ((uintptr_t)amd64_native_kernel_entry>=AMD64_KERNEL_LOAD_BASE &&
        h->magic==AMD64_NATIVE_HANDOFF_MAGIC && h->bytes==sizeof(*h) &&
        h->current.base==cr3 && sp>=h->stack_base && sp<h->stack_base+h->stack_bytes &&
        data==0x5abc && !zero[1023] && h->vm_module_alias[0]==127 && !state[0]) {
        zero[1023]=1;
        state[0]=42;
        if (zero[1023] && state[0]==42)
            serial_write("NATIVE: CR3 STACK BSS HANDOFF OK\r\n");
    }
    for (;;) __asm__ volatile("cli; hlt");
}
