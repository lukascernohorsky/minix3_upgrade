/* Host memory-only check of real long-mode descriptor bytes. */
#include "../include/native_cpu_tables.h"
#include <string.h>

int main(void)
{
    struct amd64_native_gdt gdt, oldg;
    struct amd64_native_tss tss, oldt;
    struct gatedesc_s gate, oldgate;
    struct desctableptr_s ptr, oldptr;
    uint64_t ist[7]={UINT64_C(0xffff800012349000),0,UINT64_C(0xffff80001234a000),0,0,0,0};
    const uint64_t base=UINT64_C(0xffff800012345000);
    const uint64_t rsp=UINT64_C(0xffff800012348000);
    const uint64_t entry=UINT64_C(0xffff800012345678);
    const uint8_t expected[56]={
        0,0,0,0,0,0,0,0,
        0xff,0xff,0,0,0,0x9b,0xaf,0,
        0xff,0xff,0,0,0,0x93,0xcf,0,
        0xff,0xff,0,0,0,0xf3,0xcf,0,
        0xff,0xff,0,0,0,0xfb,0xaf,0,
        0x67,0,0x00,0x50,0x34,0x89,0,0x12,
        0x00,0x80,0xff,0xff,0,0,0,0
    };
    const uint8_t expected_gate[16]={
        0x78,0x56,0x08,0,3,0xef,0x34,0x12,
        0x00,0x80,0xff,0xff,0,0,0,0
    };
    memset(&gdt,0xff,sizeof(gdt)); memset(&tss,0xff,sizeof(tss));
    if (minix_amd64_native_cpu_tables(&gdt,&tss,base,rsp,ist) ||
        memcmp(&gdt,expected,sizeof(expected))) return 1;
    if (tss.rsp[0]!=rsp || tss.rsp[1] || tss.rsp[2] ||
        tss.ist[0]!=ist[0] || tss.ist[1] || tss.ist[2]!=ist[2] ||
        tss.ist[3] || tss.ist[4] || tss.ist[5] || tss.ist[6] ||
        tss.reserved0 || tss.reserved1 || tss.reserved2 || tss.reserved3 ||
        tss.iomap_base!=104) return 2;
    oldg=gdt; oldt=tss;
    if (!minix_amd64_native_cpu_tables(&gdt,&tss,base,rsp+1,ist) ||
        !minix_amd64_native_cpu_tables(&gdt,&tss,UINT64_C(0x00007ffffffffff8),rsp,ist) ||
        !minix_amd64_native_cpu_tables(&gdt,&tss,UINT64_MAX-7,rsp,ist) ||
        !minix_amd64_native_cpu_tables(&gdt,&tss,base,UINT64_C(0x0000800000000000),ist) ||
        !minix_amd64_native_cpu_tables(&gdt,&tss,0,rsp,ist)) return 3;
    ist[1]=1;
    if (!minix_amd64_native_cpu_tables(&gdt,&tss,base,rsp,ist) ||
        memcmp(&gdt,&oldg,sizeof(gdt)) || memcmp(&tss,&oldt,sizeof(tss))) return 4;
    if (minix_amd64_native_interrupt_gate(&gate,entry,3,3,1) ||
        memcmp(&gate,expected_gate,sizeof(expected_gate))) return 5;
    if (minix_amd64_native_interrupt_gate(&gate,entry,0,0,0) ||
        gate.ist || gate.p_dpl_type!=0x8e || gate.selector!=8 ||
        gate.reserved) return 6;
    oldgate=gate;
    if (!minix_amd64_native_interrupt_gate(&gate,0,0,0,0) ||
        !minix_amd64_native_interrupt_gate(&gate,UINT64_C(0x0000800000000000),0,0,0) ||
        !minix_amd64_native_interrupt_gate(&gate,entry,8,0,0) ||
        !minix_amd64_native_interrupt_gate(&gate,entry,0,1,0) ||
        !minix_amd64_native_interrupt_gate(&gate,entry,0,0,2) ||
        memcmp(&gate,&oldgate,sizeof(gate))) return 7;
    if (minix_amd64_native_table_pointer(&ptr,base,56) ||
        ptr.limit!=55 || ptr.base!=base ||
        minix_amd64_native_table_pointer(&ptr,base,256*16) ||
        ptr.limit!=4095 || ptr.base!=base ||
        minix_amd64_native_table_pointer(&ptr,base,65536) ||
        ptr.limit!=65535) return 8;
    oldptr=ptr;
    if (!minix_amd64_native_table_pointer(&ptr,base,0) ||
        !minix_amd64_native_table_pointer(&ptr,base,65537) ||
        !minix_amd64_native_table_pointer(&ptr,UINT64_MAX,2) ||
        !minix_amd64_native_table_pointer(&ptr,UINT64_C(0x00007ffffffffff8),56) ||
        memcmp(&ptr,&oldptr,sizeof(ptr))) return 9;
    return 0;
}
