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
#include <sys/exec_elf.h>
#include <machine/elf.h>
#include <machine/vmparam.h>
#include <libexec.h>
#include <assert.h>
#include <errno.h>
#include <string.h>
#include <stdlib.h>

static int clears, mapped, allocations;
static vir_bytes rem_addr;
static size_t rem_len;
static int copy_unexpected(struct exec_info *e, off_t o, vir_bytes a, size_t n)
{ (void)e; (void)o; (void)a; (void)n; return ENOMEM; }
static int alloc_unexpected(struct exec_info *e, vir_bytes a, size_t n)
{ (void)e; (void)a; (void)n; return ENOMEM; }
static int alloc_record(struct exec_info *e, vir_bytes a, size_t n)
{ (void)e; if (!allocations++) { rem_addr=a; rem_len=n; } return OK; }
static int clear_record(struct exec_info *e)
{ (void)e; ++clears; return OK; }
static int map_record(struct exec_info *e, vir_bytes a, vir_bytes n,
    vir_bytes o, u16_t c, int p)
{ (void)e; (void)a; (void)n; (void)o; (void)c; (void)p; ++mapped; return OK; }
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
fi
