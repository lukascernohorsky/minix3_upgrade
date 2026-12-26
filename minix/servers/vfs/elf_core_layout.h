#ifndef _VFS_ELF_CORE_LAYOUT_H_
#define _VFS_ELF_CORE_LAYOUT_H_

#include <sys/exec_elf.h>
#include <sys/types.h>
#include <sys/stdint.h>
#include <machine/elf.h>
#include <string.h>

/* ELF64 segment sizes are Xwords, even though Elf_Word is 32 bits. */
typedef __typeof__(((Elf_Phdr *)0)->p_filesz) elf_core_size_t;

static inline void fill_elf_header (Elf_Ehdr *elf_header, int phnum)
{
  memset((void *) elf_header, 0, sizeof(Elf_Ehdr));

  elf_header->e_ident[EI_MAG0] = ELFMAG0;
  elf_header->e_ident[EI_MAG1] = ELFMAG1;
  elf_header->e_ident[EI_MAG2] = ELFMAG2;
  elf_header->e_ident[EI_MAG3] = ELFMAG3;
  elf_header->e_ident[EI_CLASS] = ELF_TARG_CLASS;
  elf_header->e_ident[EI_DATA] = ELF_TARG_DATA;
  elf_header->e_ident[EI_VERSION] = EV_CURRENT;
  elf_header->e_ident[EI_OSABI] = ELFOSABI_FREEBSD;
  elf_header->e_type = ET_CORE;
  elf_header->e_machine = ELF_TARG_MACH;
  elf_header->e_version = EV_CURRENT;
  elf_header->e_ehsize = sizeof(Elf_Ehdr);
  elf_header->e_phoff = sizeof(Elf_Ehdr);
  elf_header->e_phentsize = sizeof(Elf_Phdr);
  elf_header->e_phnum = phnum;
}

/*===========================================================================*
 *				fill_prog_header        		     *
 *===========================================================================*/
static inline void fill_prog_header (Elf_Phdr *prog_header, Elf_Word p_type,
	Elf_Off p_offset, Elf_Addr p_vaddr, Elf_Word p_flags,
	elf_core_size_t p_filesz, elf_core_size_t p_memsz)
{

  memset((void *) prog_header, 0, sizeof(Elf_Phdr));

  prog_header->p_type = p_type;
  prog_header->p_offset = p_offset;
  prog_header->p_vaddr = p_vaddr;
  prog_header->p_flags = p_flags;
  prog_header->p_filesz = p_filesz;
  prog_header->p_memsz = p_memsz;

}



/* The ELF format cannot represent a wrapped offset or virtual range.
 * Limit the file position to the native signed off_t range as well.
 * Validate the entire layout before the caller emits any bytes. */
static inline int elf_core_assign_offsets(Elf_Phdr *phdrs, int phnum)
{
  Elf_Off offset;
  const Elf_Off format_max = (Elf_Off)~(Elf_Off)0;
  Elf_Off max = format_max;
  int i;

  if (sizeof(Elf_Off) >= sizeof(off_t))
    max = (Elf_Off)(sizeof(off_t) == 4 ? INT32_MAX : INT64_MAX);
  if (phnum <= 0 ||
      (unsigned int)phnum > (max - sizeof(Elf_Ehdr)) / sizeof(Elf_Phdr))
    return 0;
  offset = sizeof(Elf_Ehdr) + (Elf_Off)phnum * sizeof(Elf_Phdr);
  for (i = 0; i < phnum; i++) {
    if (phdrs[i].p_filesz > max - offset ||
        (phdrs[i].p_type == PT_LOAD &&
         phdrs[i].p_memsz > (Elf_Addr)~(Elf_Addr)0 - phdrs[i].p_vaddr))
      return 0;
    phdrs[i].p_offset = offset;
    offset += phdrs[i].p_filesz;
  }
  return 1;
}
#endif /* _VFS_ELF_CORE_LAYOUT_H_ */
