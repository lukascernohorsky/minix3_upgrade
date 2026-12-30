#define main prior_boot_fixture_main
#include "test_x86_initial_vm_boot.c"
#undef main
#include "native_pre_entry.h"
#include "native_loader.h"
#include <sys/exec_elf.h>

extern const unsigned char image_start[],image_end[];
#define LOAD_PHYS UINT64_C(0x700000)
#define RAW_PHYS UINT64_C(0x100000)
#define STATE_PHYS UINT64_C(0x1000000)
#define STACK_PHYS UINT64_C(0x1800000)
#define TRANSFER UINT64_C(0x900000)
static _Alignas(4096) unsigned char image_copy[64*4096], altered[64*4096];
static _Alignas(4096) union { struct amd64_native_pre_entry_state s; unsigned char bytes[AMD64_NATIVE_STATE_WINDOW]; } state;
static _Alignas(4096) unsigned char loader_stack[AMD64_NATIVE_STACK_MIN];
static _Alignas(4096) struct amd64_native_handoff handoff;
static struct amd64_loader_input in;
static struct amd64_efi_memory_descriptor descriptors[11];
static uint64_t entry;
static void region(size_t i,uint32_t type,uint64_t base,size_t bytes)
{ descriptors[i]=(struct amd64_efi_memory_descriptor){.type=type,.physical_start=base,.pages=bytes/P}; }

int main(void)
{
    CHECK(fresh_boot()==0);
    Elf_Ehdr *vm_e=(void *)module_file;
    Elf_Phdr *vm_p=(void *)(module_file+sizeof(*vm_e));
    vm_e->e_entry=UINT64_C(0x20000004); vm_p[0].p_vaddr=UINT64_C(0x20000000); vm_p[1].p_vaddr=UINT64_C(0x20002000);
    size_t size=(size_t)(image_end-image_start);
    struct amd64_kernel_load_plan plan;
    CHECK(amd64_loader_plan_kernel(image_start,size,&plan)==0 && plan.bytes<=sizeof image_copy);
    CHECK(plan.segment[0].prot==AMD64_ROOT_EXEC && plan.segment[1].prot==0 && plan.segment[2].prot==AMD64_ROOT_WRITE);
    memcpy(altered,image_start,size);
    Elf64_Ehdr *eh=(void *)altered; Elf64_Phdr *ph=(void *)(altered+eh->e_phoff);
    uint32_t flags=ph[0].p_flags; ph[0].p_flags|=PF_W;
    CHECK(amd64_loader_plan_kernel(altered,size,&plan)!=0); ph[0].p_flags=flags;
    uint64_t va=ph[1].p_vaddr; ph[1].p_vaddr=ph[0].p_vaddr;
    CHECK(amd64_loader_plan_kernel(altered,size,&plan)!=0); ph[1].p_vaddr=va;
    uint64_t saved=eh->e_entry; eh->e_entry=ph[2].p_vaddr;
    CHECK(amd64_loader_plan_kernel(altered,size,&plan)!=0); eh->e_entry=saved;
    uint64_t length=ph[2].p_filesz; ph[2].p_filesz=ph[2].p_memsz+1;
    CHECK(amd64_loader_plan_kernel(altered,size,&plan)!=0); ph[2].p_filesz=length;
    CHECK(amd64_loader_plan_kernel(altered,sizeof(*eh)-1,&plan)!=0);
    CHECK(amd64_loader_plan_kernel(image_start,size,&plan)==0);
    const size_t hbytes=(sizeof handoff+P-1)&~(P-1), rawbytes=(size+P-1)&~(P-1);
    in.image=image_start; in.image_bytes=size; in.kernel_copy=image_copy; in.kernel_phys=LOAD_PHYS; in.kernel_bytes=plan.bytes;
    in.table_copy=old_tables[0]; in.table_phys=OLD_BASE; in.table_va=(uintptr_t)old_tables; in.table_pages=OLDT; in.physical_bits=48;
    in.efi_map=descriptors; in.efi_bytes=sizeof descriptors; in.efi_stride=sizeof descriptors[0]; in.efi_version=1;
    in.module_count=NR_BOOT_MODULES+1; in.kernel_index=3;
    for(size_t i=0;i<in.module_count;++i) in.modules[i]=(struct minix_amd64_boot_module){RAW_PHYS+rawbytes+(i+1)*P,RAW_PHYS+rawbytes+(i+2)*P};
    in.modules[in.kernel_index]=(struct minix_amd64_boot_module){RAW_PHYS,RAW_PHYS+size};
    int idx=minix_amd64_service_index(VM_PROC_NR,(int)in.module_count,(int)in.kernel_index);
    in.modules[idx]=(struct minix_amd64_boot_module){MOD_BASE,MOD_BASE+sizeof module_file};
    region(0,AMD64_EFI_LOADER_DATA,RAW_PHYS,rawbytes+(in.module_count+2)*P);
    region(1,AMD64_EFI_LOADER_DATA,LOAD_PHYS,plan.bytes);
    region(2,AMD64_EFI_LOADER_CODE,TRANSFER,P);
    region(3,AMD64_EFI_LOADER_DATA,STATE_PHYS,sizeof state);
    region(4,AMD64_EFI_LOADER_DATA,STACK_PHYS,sizeof loader_stack+hbytes);
    region(5,AMD64_EFI_CONVENTIONAL_MEMORY,NEW_BASE,TOTAL*P+2*P);
    region(6,AMD64_EFI_LOADER_DATA,MOD_BASE,sizeof module_file);
    region(7,AMD64_EFI_LOADER_DATA,OLD_BASE,OLDT*P);
    region(8,AMD64_EFI_LOADER_DATA,PUBLIC_PHYS,P);
    region(9,AMD64_EFI_ACPI_MEMORY_NVS,UINT64_C(0x5000000),2*P);
    region(10,AMD64_EFI_ACPI_RECLAIM_MEMORY,UINT64_C(0x4000000),3*P);
    in.extra[0]=(struct amd64_kernel_root_span){TRANSFER,TRANSFER,P,AMD64_ROOT_EXEC};
    in.extra[1]=(struct amd64_kernel_root_span){(uintptr_t)&state,STATE_PHYS,sizeof state,AMD64_ROOT_WRITE};
    in.extra[2]=(struct amd64_kernel_root_span){(uintptr_t)loader_stack,STACK_PHYS,sizeof loader_stack,AMD64_ROOT_WRITE};
    in.extra[3]=(struct amd64_kernel_root_span){(uintptr_t)&handoff,STACK_PHYS+sizeof loader_stack,hbytes,0};
    /* The host-linked live kernel information page lies outside the
     * embedded ELF, so publish its real supervisor mapping explicitly. */
    in.extra[4]=supervisor[2];
    in.extra_count=5; in.transition_phys=TRANSFER; in.transition_bytes=P;
    in.state_va=(uintptr_t)&state; in.state_bytes=sizeof state; in.handoff_va=(uintptr_t)&handoff;
    in.stack_va=(uintptr_t)loader_stack; in.stack_bytes=sizeof loader_stack;
    in.vm_alias_va=(uintptr_t)reserve; in.vm_module_va=(uintptr_t)module_file;
    in.vm_table_pages=TABLES; in.vm_payload_pages=PAYLOAD; in.user_sp=UINT64_C(0x30000000); in.user_end=in.user_sp;
    entry=0x1234;
    in.efi_version=2; CHECK(amd64_loader_prepare(&in,&handoff,&entry)!=0 && entry==0x1234 && !handoff.magic); in.efi_version=1;
    descriptors[5].physical_start=STACK_PHYS; CHECK(amd64_loader_prepare(&in,&handoff,&entry)!=0 && !handoff.magic); descriptors[5].physical_start=NEW_BASE;
    descriptors[6].type=AMD64_EFI_CONVENTIONAL_MEMORY; CHECK(amd64_loader_prepare(&in,&handoff,&entry)!=0 && !handoff.magic); descriptors[6].type=AMD64_EFI_LOADER_DATA;
    in.extra[3].va=in.extra[2].va; CHECK(amd64_loader_prepare(&in,&handoff,&entry)!=0 && !handoff.magic); in.extra[3].va=(uintptr_t)&handoff;
    in.vm_alias_va=in.vm_module_va; CHECK(amd64_loader_prepare(&in,&handoff,&entry)!=0 && !handoff.magic); in.vm_alias_va=(uintptr_t)reserve;
    in.table_pages=1; CHECK(amd64_loader_prepare(&in,&handoff,&entry)!=0 && !handoff.magic); in.table_pages=OLDT;
    CHECK(amd64_loader_prepare(&in,&handoff,&entry)==0 && entry==plan.entry && handoff.magic==AMD64_NATIVE_HANDOFF_MAGIC);
    CHECK(handoff.vm_base==NEW_BASE && handoff.current.base==OLD_BASE && handoff.current.words==old_tables[0]);
    CHECK(handoff.inventory.acpi_region_count==2 &&
        handoff.inventory.acpi_regions[0].base==UINT64_C(0x4000000) &&
        handoff.inventory.acpi_regions[0].type==AMD64_EFI_ACPI_RECLAIM_MEMORY &&
        handoff.inventory.acpi_regions[1].base==UINT64_C(0x5000000) &&
        handoff.inventory.acpi_regions[1].type==AMD64_EFI_ACPI_MEMORY_NVS);
    for(unsigned i=0;i<3;++i) {
        const struct amd64_kernel_load_segment *s=&plan.segment[i];
        CHECK(!memcmp(image_copy+s->va-AMD64_KERNEL_LOAD_BASE,image_start+s->offset,s->filesz));
        for(size_t j=s->filesz;j<s->mapped_bytes;++j) CHECK(!image_copy[s->va-AMD64_KERNEL_LOAD_BASE+j]);
        CHECK(amd64_kernel_boot_supervisor(&handoff.current,s->va,LOAD_PHYS+s->va-AMD64_KERNEL_LOAD_BASE,s->prot)==OK);
    }
    CHECK(amd64_kernel_boot_supervisor(&handoff.current,(uintptr_t)old_tables,OLD_BASE,AMD64_ROOT_WRITE)==OK);
    uint64_t sp=(uintptr_t)loader_stack+sizeof loader_stack-8;
    kinfo_t *prepared=amd64_kernel_pre_entry(&handoff,&state.s,sp,2);
    CHECK(prepared==&state.s.info && prepared->memmap[0].mm_base_addr==NEW_BASE);
    CHECK(prepared->kernel_allocated_bytes==(int)(plan.bytes+OLDT*P+sizeof state+sizeof loader_stack+hbytes+2*P));
    kinfo=*prepared;
    arch_boot_proc(&ip,&target);
    CHECK(state.s.vm.state==AMD64_BOOT_VM_READY && target.p_seg.p_cr3==NEW_BASE && target.p_reg.pc==UINT64_C(0x20000004));
    CHECK(RTS_ISSET(&target,RTS_BOOTINHIBIT|RTS_VMINHIBIT|RTS_PROC_STOP));
    return 0;
}
