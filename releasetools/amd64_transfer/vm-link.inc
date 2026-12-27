# Link the complete VM object set, including units not reached by the
# freestanding boot. This catches duplicate definitions across TUs.
mkdir -p "$out/vm-objects"
for unit in acl alloc break cache dma_lease dma_lease_vm exit fdref fork \
    main mem_anon mem_anon_contig mem_cache mem_directphys mem_file mem_shared \
    mmap pagefaults pb region regionavl rs slaballoc utility vfs \
    arch/x86_64/pagetable arch/x86_64/pt64_core arch/x86_64/pt64_vm_range \
    arch/x86_64/pt64_vm_boot_image arch/x86_64/pt64_vm_arena arch/x86_64/pt64_vm_reservation; do
    compile -U__kernel__ -D_SYSTEM=1 -iquote "$vm" -iquote "$vm/arch/x86_64" \
        -fno-common -fno-pie -Wformat "$vm/$unit.c" -o "$out/vm-objects/${unit##*/}.o"
done
ld -m elf_x86_64 -r "$out"/vm-objects/*.o -o "$out/vm.rel"
nm -u "$out/vm.rel" > "$out/vm.imports"
if grep -E ' (pt_(bind_boot|prepare_service|init|new|free|assert|writemap|checkrange|writable)|vm_(start_boot_services|init_boot_tables|allocpage|allocpages|freepages|mappages)|get_vm_self_pages|pt64_vm_.*|vm_pt64_.*)$' "$out/vm.imports"; then
    exit 1
fi
echo 'PASS: relocatable VM link, 25 common and 6 amd64 units'
