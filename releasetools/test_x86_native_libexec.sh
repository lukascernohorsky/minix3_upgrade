#!/bin/sh
# Real libexec compile-only, plus a host ABI exercise of metadata/callbacks.
# No target execution, process memory mapping, or system calls from libexec.
set -eu
[ "$#" -eq 1 ] || { echo "usage: $0 STAGED_HEADERS" >&2; exit 2; }
headers=$(cd "$1" && pwd -P)
cd "$(dirname "$0")/.."; root=$PWD
. "$root/releasetools/x86-native-archive-tools.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
x86_archive_mode
if [ "$native_archive" = yes ]; then label='actual MINIX Clang'; else label='host-model GCC'; fi
x86_archive_check_input "$headers"
set -- $(awk '/^SRCS[[:space:]]*=/{sub(/^SRCS[[:space:]]*=[[:space:]]*/, ""); print}' minix/lib/libexec/Makefile)
test "$*" = 'exec_elf.c exec_general.c'
cat > "$work/client.c" <<'C'
#define _SYSTEM 1
#include <minix/type.h>
#include <minix/const.h>
#include <sys/param.h>
#include <sys/mman.h>
#include <sys/exec_elf.h>
#include <machine/elf.h>
#include <machine/vmparam.h>
#include <libexec.h>
#include <assert.h>
#include <errno.h>
#include <string.h>
#include <stdlib.h>

static int clears, mapped, allocations, map_prot, fail_alloc, fail_clear;
#if defined(__LP64__)
static int fail_copy_clear;
#endif
static vir_bytes rem_addr;
static size_t rem_len;
static int copy_unexpected(struct exec_info *e, off_t o, vir_bytes a, size_t n)
{ (void)e; (void)o; (void)a; (void)n; return ENOMEM; }
static int alloc_unexpected(struct exec_info *e, vir_bytes a, size_t n)
{ (void)e; (void)a; (void)n; return ENOMEM; }
static int alloc_record(struct exec_info *e, vir_bytes a, size_t n)
{ (void)e; if (!allocations++) { rem_addr=a; rem_len=n; } return fail_alloc ? ENOMEM : OK; }
static int clear_record(struct exec_info *e)
{ (void)e; ++clears; return fail_clear ? ENOMEM : OK; }
static int map_record(struct exec_info *e, vir_bytes a, vir_bytes n,
    vir_bytes o, u16_t c, int p)
{ (void)e; (void)a; (void)n; (void)o; (void)c; map_prot=p; ++mapped; return OK; }
#if defined(__LP64__)
static int copy_record(struct exec_info *e, off_t o, vir_bytes a, size_t n)
{ (void)e; (void)o; (void)a; (void)n; return OK; }
static int clear_memory(struct exec_info *e, vir_bytes a, size_t n)
{ (void)e; (void)a; (void)n; return fail_copy_clear ? ENOMEM : OK; }
#endif
/* Host-only fixture provides the NetBSD assertion reporting symbol. */
void __assert13(const char *f, int n, const char *fn, const char *x)
{ (void)f; (void)n; (void)fn; (void)x; abort(); }

int main(void)
{
    union { Elf_Ehdr alignment; char data[2048]; } file;
    Elf_Ehdr *eh=(Elf_Ehdr *)file.data;
    Elf_Phdr *ph=(Elf_Phdr *)(file.data+sizeof(*eh));
    struct exec_info e;
    char path[16];
    size_t i;
    memset(&file,0,sizeof(file)); memset(&e,0,sizeof(e));
    memcpy(eh->e_ident,ELFMAG,SELFMAG);
    eh->e_ident[EI_CLASS]=ELF_TARG_CLASS;
    eh->e_ident[EI_DATA]=ELF_TARG_DATA;
    eh->e_ident[EI_VERSION]=EV_CURRENT;
    eh->e_machine=ELF_TARG_MACH; eh->e_type=ET_EXEC;
    eh->e_version=ELF_TARG_VER; eh->e_ehsize=sizeof(*eh);
    eh->e_phentsize=sizeof(*ph); eh->e_phoff=sizeof(*eh);
#if defined(__LP64__)
    eh->e_phnum=12; /* Actual ELF64 program header table exceeds one sector. */
#else
    eh->e_phnum=2;
#endif
    i=eh->e_phnum-1;
    ph[i].p_type=PT_INTERP; ph[i].p_offset=sizeof(file.data)-4;
    ph[i].p_filesz=4; memcpy(file.data+ph[i].p_offset,"ldx",4);
    if (elf_has_interpreter(file.data,sizeof(file.data),path,sizeof(path))!=1 ||
        strcmp(path,"ldx")) return 1;
    if (elf_has_interpreter(file.data,sizeof(*eh)+i*sizeof(*ph),path,sizeof(path))!=0)
        return 2;
    eh->e_ident[EI_CLASS]=ELFCLASSNONE;
    if (elf_has_interpreter(file.data,sizeof(file.data),path,sizeof(path))!=0) return 3;
    eh->e_ident[EI_CLASS]=ELF_TARG_CLASS; eh->e_machine=EM_NONE;
    if (elf_has_interpreter(file.data,sizeof(file.data),path,sizeof(path))!=0) return 4;
    eh->e_machine=ELF_TARG_MACH;
    ph[i].p_offset=(Elf_Off)sizeof(file.data);
    if (elf_has_interpreter(file.data,sizeof(file.data),path,sizeof(path))!=-1) return 5;

    /* Ordinary loader metadata only; callbacks do not allocate/map memory. */
    memset(ph,0,eh->e_phnum*sizeof(*ph)); eh->e_phnum=1;
    ph[0].p_type=PT_LOAD; ph[0].p_flags=PF_R|PF_X;
    ph[0].p_filesz=PAGE_SIZE;
#if defined(__LP64__)
    ph[0].p_vaddr=UINT64_C(0x100000000);
    ph[0].p_memsz=UINT64_C(0x100002000);
    e.stack_high=UINT64_C(0x300000000);
#else
    ph[0].p_vaddr=0x10000000;
    ph[0].p_memsz=0x3000;
    e.stack_high=0x30000000;
#endif
    eh->e_entry=ph[0].p_vaddr;
    e.hdr=file.data; e.hdr_len=sizeof(file.data);
    e.filesize=PAGE_SIZE; e.stack_size=PAGE_SIZE;
    e.copymem=copy_unexpected; e.clearmem=alloc_unexpected;
    e.allocmem_prealloc_cleared=alloc_unexpected;
    e.allocmem_prealloc_junk=alloc_unexpected; e.allocmem_ondemand=alloc_record;
    e.clearproc=clear_record; e.memmap=map_record;
    if (libexec_load_elf(&e)!=OK || clears!=1 || mapped!=1 || allocations!=2 ||
        rem_addr!=ph[0].p_vaddr+PAGE_SIZE ||
        rem_len!=ph[0].p_memsz-PAGE_SIZE ||
        e.pc!=eh->e_entry || e.load_base!=ph[0].p_vaddr) return 6;
    clears=mapped=allocations=0;
    e.filesize=0;
    if (libexec_load_elf(&e)!=ENOEXEC || clears || mapped || allocations) return 7;
#if defined(__LP64__)
    if (map_prot != (PROT_READ|PROT_EXEC)) return 8;
    e.filesize=PAGE_SIZE;
    struct exec_info initial=e;
    Elf_Phdr original=ph[0];
    Elf_Addr original_entry=eh->e_entry;
#define REJECT(code) do { \
    clears=mapped=allocations=0; \
    if (libexec_load_elf(&e)!=ENOEXEC || clears || mapped || allocations || \
        e.stack_size != initial.stack_size || e.stack_high != initial.stack_high || \
        e.pc != initial.pc || e.load_base != initial.load_base) return (code); \
    e=initial; ph[0]=original; eh->e_entry=original_entry; eh->e_phnum=1; \
} while(0)
    ph[0].p_filesz=2*PAGE_SIZE; ph[0].p_memsz=PAGE_SIZE; e.filesize=2*PAGE_SIZE;
    REJECT(9);
    ph[0].p_memsz=UINT64_MAX; REJECT(10);
    ph[0].p_vaddr=(UINT64_C(1)<<47)-PAGE_SIZE; REJECT(11);
    ph[0].p_vaddr=0; REJECT(12);
    ph[0].p_flags|=PF_W; REJECT(13);
    ph[0].p_flags=PF_R; REJECT(14);
    eh->e_entry=ph[0].p_vaddr+ph[0].p_filesz; REJECT(15);
    eh->e_entry=UINT64_MAX; REJECT(16);
    ph[0].p_align=3; REJECT(17);
    ph[0].p_align=PAGE_SIZE; ph[0].p_offset=1; e.filesize=PAGE_SIZE+1; REJECT(18);
    e.load_offset=1; REJECT(19);
    e.load_offset=(UINT64_C(1)<<47); REJECT(20);
    /* Stack overlaps image. Restore original stack metadata before comparing
     * rejected output to its own input. */
    e.stack_high=ph[0].p_vaddr+2*PAGE_SIZE;
    if (libexec_load_elf(&e)!=ENOEXEC || clears || mapped || allocations ||
        e.stack_high!=ph[0].p_vaddr+2*PAGE_SIZE) return 21;
    e=initial;
    e.stack_size=UINT64_MAX;
    if (libexec_load_elf(&e)!=ENOEXEC || clears || mapped || allocations ||
        e.stack_size!=UINT64_MAX) return 22;
    e=initial;
    eh->e_phnum=2; ph[1]=ph[0]; ph[1].p_flags=PF_R|PF_W;
    REJECT(23);
    /* A second valid, nonoverlapping writable segment must still work. */
    eh->e_phnum=2; ph[1]=ph[0]; ph[1].p_vaddr=ph[0].p_vaddr+ph[0].p_memsz;
    ph[1].p_memsz=PAGE_SIZE; ph[1].p_flags=PF_R|PF_W;
    clears=mapped=allocations=0;
    if (libexec_load_elf(&e)!=OK || clears!=1 || mapped!=2 ||
        allocations!=2 || map_prot!=(PROT_READ|PROT_WRITE)) return 24;
    e=initial; eh->e_phnum=1; clears=mapped=allocations=0;
    fail_clear=1;
    if (libexec_load_elf(&e)!=ENOMEM || clears!=1 || mapped || allocations) return 25;
    fail_clear=0; clears=mapped=allocations=0; fail_alloc=1;
    if (libexec_load_elf(&e)!=ENOMEM || clears!=2 || mapped!=1 || allocations!=1) return 26;
    fail_alloc=0; clears=mapped=allocations=0;
    e=initial; e.memmap=0; e.copymem=copy_record;
    e.clearmem=clear_memory; e.allocmem_prealloc_junk=alloc_record; fail_copy_clear=1;
    if (libexec_load_elf(&e)!=ENOMEM || clears!=2 || mapped || allocations!=1) return 27;
    e=initial; eh->e_phnum=2; ph[1]=ph[0];
    ph[1].p_vaddr=ph[0].p_vaddr+ph[0].p_memsz;
    ph[1].p_flags=PF_R|PF_W; ph[1].p_filesz=0; ph[1].p_memsz=PAGE_SIZE;
    e.allocmem_prealloc_junk=alloc_record; e.clearmem=clear_memory;
    fail_copy_clear=0; clears=mapped=allocations=0;
    if (libexec_load_elf(&e)!=OK || clears!=1 || mapped!=1 || allocations!=3)
        return 28;
    e=initial; eh->e_phnum=1; eh->e_type=ET_DYN;
    ph[0]=original; ph[0].p_vaddr=0; eh->e_entry=0;
    e.load_offset=UINT64_C(0x100000000);
    clears=mapped=allocations=0;
    if (libexec_load_elf(&e)!=OK || clears!=1 || mapped!=1 || allocations!=2 ||
        e.pc!=e.load_offset || e.load_base!=e.load_offset) return 29;
    {
        union { Elf_Ehdr alignment; char data[sizeof(Elf_Ehdr)+257*sizeof(Elf_Phdr)]; } many;
        memset(&many,0,sizeof(many));
        memcpy(many.data,eh,sizeof(*eh));
        Elf_Ehdr *mh=(Elf_Ehdr *)many.data;
        Elf_Phdr *mp=(Elf_Phdr *)(many.data+sizeof(*mh));
        mh->e_phnum=257; *mp=ph[0]; e.hdr=many.data; e.hdr_len=sizeof(many.data);
        clears=mapped=allocations=0;
        if (libexec_load_elf(&e)!=ENOEXEC || clears || mapped || allocations) return 30;
    }
#undef REJECT
#else
    /* ELF32 retains the exact historical mmap protection request. */
    if (map_prot != PROT_READ) return 8;
#endif
    return 0;
}
C
for bits in 32 64; do
    x86_archive_model
    inc="$headers/ELF$bits"
    for src in "$@"; do
        obj="$work/${src%.c}-$bits.o"
        x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 \
            -nostdinc -I"$inc" -isystem "$builtin" -ffreestanding -fno-builtin \
            -std=gnu99 -Wformat -Werror -Iminix -Ilib/libc/include \
            -c "minix/lib/libexec/$src" -o "$obj"
        "${READELF:-readelf}" -h "$obj" > "$work/elf"
        grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf"
        grep -Eq 'Type:[[:space:]]+REL' "$work/elf"
    done
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 \
        -nostdinc -I"$inc" -isystem "$builtin" -ffreestanding -fno-builtin \
        -std=gnu99 -Wall -Wextra -Werror -Iminix -Ilib/libc/include \
        -c "$work/client.c" -o "$work/client-$bits.o"
    echo "PASS: $label ELF$bits actual libexec 2/2 production objects and typed metadata fixture; no target execution"
done
if [ "$native_archive" = no ]; then
    "${CC:-cc}" -m64 "$work/client-64.o" "$work/exec_elf-64.o" -o "$work/client"
    "$work/client"
    echo 'PASS: host-ABI ELF64 actual loader header bounds, machine/class, full-width mmap remainder and callback order'
    echo 'PASS: host-ABI ELF64 native load preflight, executable intent, BSS and callback failures'
fi
