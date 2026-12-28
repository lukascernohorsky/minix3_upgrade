#define main previous_boot_fixture_main
#include "test_x86_initial_vm_boot.c"
#undef main
#include "native_pre_entry.h"
#include "native_stacktrace.h"

#define STATE_PHYS UINT64_C(0x1000000)
#define STACK_PHYS UINT64_C(0x1800000)
static _Alignas(4096) struct amd64_native_pre_entry_state state;
static _Alignas(4096) unsigned char boot_stack[AMD64_BOOT_VM_STACK_BYTES];
static _Alignas(4096) struct amd64_native_handoff handoff;

int main(void)
{
    CHECK(fresh_boot()==0);
    size_t state_bytes=(sizeof(state)+P-1)&~(P-1);
    for (size_t off=0;off<state_bytes;off+=P)
        CHECK(vm_pt64_map(&active.pt.pt_tree,(uintptr_t)&state+off,STATE_PHYS+off,VM_PT64_WRITE)==VM_PT64_OK);
    for (size_t off=0;off<sizeof boot_stack;off+=P)
        CHECK(vm_pt64_map(&active.pt.pt_tree,(uintptr_t)boot_stack+off,STACK_PHYS+off,VM_PT64_WRITE)==VM_PT64_OK);
    handoff.magic=AMD64_NATIVE_HANDOFF_MAGIC; handoff.version=AMD64_NATIVE_HANDOFF_VERSION; handoff.bytes=sizeof handoff;
    handoff.current=boot.current;
    handoff.inventory.region_count=1; handoff.inventory.conventional_count=1;
    handoff.inventory.regions[0]=(struct amd64_bootstrap_region){ NEW_BASE-2*P, NEW_BASE+(TOTAL+2)*P, 0 };
    handoff.inventory.conventional_pages=TOTAL+4;
    handoff.module_count=NR_BOOT_MODULES+1; handoff.kernel_index=3;
    for (size_t i=0;i<handoff.module_count;++i)
        handoff.modules[i]=(struct minix_amd64_boot_module){UINT64_C(0x100000)+i*P,UINT64_C(0x100000)+(i+1)*P};
    int idx=minix_amd64_service_index(VM_PROC_NR,(int)handoff.module_count,(int)handoff.kernel_index);
    CHECK(idx==VM_PROC_NR+1);
    handoff.modules[idx]=(struct minix_amd64_boot_module){MOD_BASE,MOD_BASE+sizeof module_file};
    memcpy(handoff.supervisor,supervisor,sizeof supervisor);
    handoff.supervisor[3]=(struct amd64_kernel_root_span){(uintptr_t)&state,STATE_PHYS,state_bytes,AMD64_ROOT_WRITE};
    handoff.supervisor[4]=(struct amd64_kernel_root_span){(uintptr_t)boot_stack,STACK_PHYS,sizeof boot_stack,AMD64_ROOT_WRITE};
    size_t handoff_bytes=(sizeof(handoff)+P-1)&~(P-1);
    for (size_t off=0;off<handoff_bytes;off+=P)
        CHECK(vm_pt64_map(&active.pt.pt_tree,(uintptr_t)&handoff+off,STACK_PHYS+sizeof boot_stack+off,0)==VM_PT64_OK);
    handoff.supervisor[5]=(struct amd64_kernel_root_span){(uintptr_t)&handoff,STACK_PHYS+sizeof boot_stack,handoff_bytes,0};
    handoff.supervisor_count=6;
    handoff.stack_base=(uintptr_t)boot_stack; handoff.stack_bytes=sizeof boot_stack; handoff.kernel_va=KTEXT;
    handoff.user_sp=STOP; handoff.user_end=STOP;
    handoff.vm_base=NEW_BASE; handoff.vm_alias=reserve[0]; handoff.vm_table_pages=TABLES; handoff.vm_payload_pages=PAYLOAD;
    handoff.vm_module_alias=module_file;
    memcpy(handoff.params,"rootdev=ram\0",12);
    uint64_t sp=(uintptr_t)boot_stack+sizeof boot_stack-8;
    uintptr_t trace_low=0,trace_high=0;
    CHECK(!amd64_native_boot_stack_bounds(sp,&trace_low,&trace_high));
    handoff.version++;
    CHECK(!amd64_kernel_pre_entry(&handoff,&state,sp,2));
    handoff.version--;
    handoff.module_count--;
    CHECK(!amd64_kernel_pre_entry(&handoff,&state,sp,2));
    handoff.module_count++;
    failure_call=switch_calls+1;
    CHECK(!amd64_kernel_pre_entry(&handoff,&state,sp,2));
    failure_call=0;
    CHECK(!amd64_kernel_pre_entry(&handoff,&state,sp+1,2));
    CHECK(!amd64_kernel_pre_entry(&handoff,&state,sp,0x202));
    handoff.supervisor[3].prot=AMD64_ROOT_EXEC;
    CHECK(!amd64_kernel_pre_entry(&handoff,&state,sp,2));
    handoff.supervisor[3].prot=AMD64_ROOT_WRITE;
    handoff.supervisor[4].phys+=P;
    CHECK(!amd64_kernel_pre_entry(&handoff,&state,sp,2));
    handoff.supervisor[4].phys-=P;
    handoff.vm_module_alias+=P;
    CHECK(!amd64_kernel_pre_entry(&handoff,&state,sp,2));
    handoff.vm_module_alias-=P;
    memcpy(handoff.params,"arch=wrong\0",11);
    CHECK(!amd64_kernel_pre_entry(&handoff,&state,sp,2));
    memset(handoff.params,0,sizeof handoff.params);
    memcpy(handoff.params,"rootdev=ram\0rootdev=disk\0",25);
    CHECK(!amd64_kernel_pre_entry(&handoff,&state,sp,2));
    memset(handoff.params,0,sizeof handoff.params);
    memcpy(handoff.params,"rootdev=ram\0",12);
    handoff.reserved_count=1;
    handoff.reserved[0]=(struct amd64_boot_reservation){NEW_BASE,NEW_BASE+P};
    CHECK(!amd64_kernel_pre_entry(&handoff,&state,sp,2));
    handoff.reserved_count=0;
    CHECK(vm_pt64_map(&active.pt.pt_tree,KTEXT+2*P,NEW_BASE,VM_PT64_WRITE)==VM_PT64_OK);
    CHECK(!amd64_kernel_pre_entry(&handoff,&state,sp,2));
    struct vm_pt64_mapping old;
    CHECK(vm_pt64_unmap(&active.pt.pt_tree,KTEXT+2*P,&old)==VM_PT64_OK);
    switch_calls=0;
    CHECK(!amd64_native_boot_stack_bounds(sp,&trace_low,&trace_high));
    kinfo_t *prepared=amd64_kernel_pre_entry(&handoff,&state,sp,2);
    CHECK(amd64_native_boot_stack_bounds(sp,&trace_low,&trace_high) &&
        trace_low==(uintptr_t)boot_stack && trace_high==trace_low+sizeof boot_stack);
    CHECK(amd64_native_boot_stack_bounds(trace_low,&trace_low,&trace_high));
    CHECK(!amd64_native_boot_stack_bounds(trace_high,&trace_low,&trace_high));
    CHECK(!amd64_native_boot_stack_bounds(trace_low-1,&trace_low,&trace_high));

    CHECK(prepared==&state.info && prepared->kmess==&state.messages);
    CHECK(prepared->mods_with_kernel==NR_BOOT_MODULES+1 && prepared->kern_mod==3 &&
        prepared->mmap_size==1 && prepared->memmap[0].mm_length==(TOTAL+4)*P &&
        prepared->user_sp==STOP && prepared->vir_kern_start==KTEXT);
    CHECK(prepared->kernel_allocated_bytes==(int)(OLDT*P+3*P+state_bytes+sizeof boot_stack+handoff_bytes));
    CHECK(!strcmp(prepared->param_buf,"arch=amd64") &&
        !strcmp(prepared->param_buf+sizeof("arch=amd64"),"board=X86-I586-GENERIC-GENERIC-GENERIC") &&
        !strcmp(prepared->param_buf+sizeof("arch=amd64")+sizeof("board=X86-I586-GENERIC-GENERIC-GENERIC"),"rootdev=ram"));
    CHECK(state.vm.module_phys==MOD_BASE && state.vm.module_bytes==sizeof module_file);
    kinfo=*prepared;
    arch_boot_proc(&ip,&target);
    CHECK(state.vm.state==AMD64_BOOT_VM_READY && target.p_seg.p_cr3==NEW_BASE && target.p_reg.pc==UTEXT+4);
    CHECK(RTS_ISSET(&target,RTS_BOOTINHIBIT|RTS_VMINHIBIT|RTS_PROC_STOP));
    CHECK(!amd64_kernel_pre_entry(&handoff,&state,sp,2) && state.vm.state==AMD64_BOOT_VM_READY);
    return 0;
}
