#define _SYSTEM 1

#include <minix/type.h>
#include <minix/const.h>
#include <minix/com.h>
#include <minix/syslib.h>
#include <sys/param.h>
#include <sys/mman.h>
#include <assert.h>
#include <unistd.h>
#include <errno.h>
#include <libexec.h>
#include <string.h>
#include <machine/elf.h>
#include <machine/vmparam.h>
#include <minix/syslib.h>

/* For verbose logging */
#define ELF_DEBUG 0

#define SECTOR_SIZE 512	/* Legacy ELF32 header constraint. */

static int check_header(Elf_Ehdr *hdr);

static int elf_sane(Elf_Ehdr *hdr)
{
  if (check_header(hdr) != OK) {
     return 0;
  }

  if((hdr->e_type != ET_EXEC) && (hdr->e_type != ET_DYN)) {
     return 0;
  }

#if ELF_TARG_CLASS == ELFCLASS32
  if ((hdr->e_phoff > SECTOR_SIZE) ||
      (hdr->e_phoff + hdr->e_phentsize * hdr->e_phnum) > SECTOR_SIZE) {
#if ELF_DEBUG
	printf("libexec: peculiar phoff\n");
#endif
     return 0;
  }
#endif

  return 1;
}

static int elf_ph_sane(Elf_Phdr *phdr)
{
  if (rounddown((uintptr_t)phdr, sizeof(Elf_Addr)) != (uintptr_t)phdr) {
     return 0;
  }
  return 1;
}

static int elf_unpack(char *exec_hdr,
	size_t hdr_len, Elf_Ehdr **hdr, Elf_Phdr **phdr)
{
  if(hdr_len < sizeof(Elf_Ehdr))
	return ENOEXEC;
#if ELF_TARG_CLASS == ELFCLASS64
  if (!exec_hdr || (uintptr_t)exec_hdr % __alignof__(Elf_Ehdr))
    return ENOEXEC;
#endif

  *hdr = (Elf_Ehdr *) exec_hdr;
  if(!elf_sane(*hdr)) {
  	return ENOEXEC;
  }
  /* The first-sector rule alone does not establish that the caller supplied
   * the complete table. Check before forming or dereferencing its pointer.
   */
  if ((*hdr)->e_phoff > hdr_len ||
      (*hdr)->e_phnum > (hdr_len - (*hdr)->e_phoff) / sizeof(Elf_Phdr) ||
      ((*hdr)->e_phnum != 0 && (*hdr)->e_phoff < sizeof(Elf_Ehdr)))
	return ENOEXEC;
  *phdr = (Elf_Phdr *)(exec_hdr + (*hdr)->e_phoff);
  if(!elf_ph_sane(*phdr)) {
  	return ENOEXEC;
  }
  return OK;
}

#define IS_ELF(ehdr)	((ehdr).e_ident[EI_MAG0] == ELFMAG0 && \
			 (ehdr).e_ident[EI_MAG1] == ELFMAG1 && \
			 (ehdr).e_ident[EI_MAG2] == ELFMAG2 && \
			 (ehdr).e_ident[EI_MAG3] == ELFMAG3)

static int check_header(Elf_Ehdr *hdr)
{
  if (!IS_ELF(*hdr) ||
      hdr->e_ident[EI_CLASS] != ELF_TARG_CLASS ||
      hdr->e_machine != ELF_TARG_MACH ||
      hdr->e_ident[EI_DATA] != ELF_TARG_DATA ||
      hdr->e_ident[EI_VERSION] != EV_CURRENT ||
      hdr->e_phentsize != sizeof(Elf_Phdr) ||
      hdr->e_version != ELF_TARG_VER)
      return ENOEXEC;

  return OK;
}

/* Return >0 if there is an ELF interpreter (i.e. it is a dynamically linked
 * executable) and we could extract it successfully.
 * Return 0 if there isn't one.
 * Return <0 on error.
 */
int elf_has_interpreter(char *exec_hdr,		/* executable header */
		size_t hdr_len, char *interp, size_t maxsz)
{
  Elf_Ehdr *hdr = NULL;
  Elf_Phdr *phdr = NULL;
  int e, i;

  if((e=elf_unpack(exec_hdr, hdr_len, &hdr, &phdr)) != OK) return 0;

  for (i = 0; i < hdr->e_phnum; i++) {
      switch (phdr[i].p_type) {
      case PT_INTERP:
      	  if(!interp) return 1;
      	  if(phdr[i].p_filesz >= maxsz)
	  	return -1;
	  if(phdr[i].p_offset > hdr_len ||
	     phdr[i].p_filesz > hdr_len - phdr[i].p_offset)
	  	return -1;
	  memcpy(interp, exec_hdr + phdr[i].p_offset, phdr[i].p_filesz);
	  interp[phdr[i].p_filesz] = '\0';
	  return 1;
      default:
	  continue;
      }
  }
  return 0;
}

#if ELF_TARG_CLASS == ELFCLASS64
/* Current AMD64 backend uses four-level translation. Until a new address
 * layout is qualified, only the canonical lower half is a user image. */
#define AMD64_EXEC_USER_END (UINT64_C(1) << 47)
#define AMD64_EXEC_MAX_PHDRS LIBEXEC_NATIVE_MAX_SEGMENTS

static int
native_load_span(const Elf_Phdr *ph, vir_bytes load_offset,
    vir_bytes *base, vir_bytes *end, vir_bytes *start)
{
    uint64_t va, last;
    if (ph->p_filesz > ph->p_memsz ||
        ph->p_vaddr >= AMD64_EXEC_USER_END ||
        load_offset >= AMD64_EXEC_USER_END - ph->p_vaddr)
        return ENOEXEC;
    va = ph->p_vaddr + load_offset;
    if (va < PAGE_SIZE || ph->p_memsz > AMD64_EXEC_USER_END - va)
        return ENOEXEC;
    last = va + ph->p_memsz;
    *base = va & ~(uint64_t)(PAGE_SIZE - 1);
    *end = (last + PAGE_SIZE - 1) & ~(uint64_t)(PAGE_SIZE - 1);
    *start = va;
    return OK;
}

/* Validate all native image and stack ranges before the first destructive
 * callback. The old loader maps/clears each segment independently, so shared
 * boundary pages cannot safely be admitted. This is a conservative port
 * contract, not a claim that VM already enforces the requested permissions. */
static int
native_load_preflight(const struct exec_info *e, const Elf_Ehdr *hdr,
    const Elf_Phdr *phdr)
{
    uint64_t stack_size, stack_high, stack_low, entry;
    int entry_found = 0;
    if (!hdr->e_phnum || hdr->e_phnum > AMD64_EXEC_MAX_PHDRS ||
        !e->stack_size || e->stack_size > AMD64_EXEC_USER_END ||
        e->stack_high > AMD64_EXEC_USER_END ||
        (e->load_offset & (PAGE_SIZE - 1)) ||
        hdr->e_entry >= AMD64_EXEC_USER_END ||
        e->load_offset >= AMD64_EXEC_USER_END - hdr->e_entry)
        return ENOEXEC;
    stack_size = (e->stack_size + PAGE_SIZE - 1) & ~(uint64_t)(PAGE_SIZE - 1);
    stack_high = e->stack_high & ~(uint64_t)(PAGE_SIZE - 1);
    if (stack_high <= PAGE_SIZE || stack_size > stack_high - PAGE_SIZE)
        return ENOEXEC;
    stack_low = stack_high - stack_size;
    entry = hdr->e_entry + e->load_offset;

    for (size_t i = 0; i < hdr->e_phnum; ++i) {
        const Elf_Phdr *ph = &phdr[i];
        if (e->filesize < 0 || ph->p_offset > (uint64_t)e->filesize ||
            ph->p_filesz > (uint64_t)e->filesize - ph->p_offset)
            return ENOEXEC;
        vir_bytes base, end, va;
        if (ph->p_type != PT_LOAD)
            continue;
        if (ph->p_filesz > ph->p_memsz)
            return ENOEXEC;
        if (!ph->p_memsz)
            continue;
        if (native_load_span(ph, e->load_offset, &base, &end, &va) != OK ||
            (ph->p_flags & (PF_W | PF_X)) == (PF_W | PF_X) ||
            (base < stack_high && stack_low < end) ||
            (ph->p_align > 1 && ((ph->p_align & (ph->p_align - 1)) ||
             (ph->p_vaddr & (ph->p_align - 1)) != (ph->p_offset & (ph->p_align - 1)) ||
             (e->load_offset & (ph->p_align - 1)))))
            return ENOEXEC;
        if ((ph->p_flags & PF_X) && entry >= va && entry - va < ph->p_filesz)
            entry_found = 1;
        for (size_t j = 0; j < i; ++j) {
            vir_bytes prev_base, prev_end, prev_va;
            if (phdr[j].p_type != PT_LOAD || !phdr[j].p_memsz)
                continue;
            if (native_load_span(&phdr[j], e->load_offset,
                &prev_base, &prev_end, &prev_va) != OK ||
                (base < prev_end && prev_base < end))
                return ENOEXEC;
        }
    }
    return entry_found ? OK : ENOEXEC;
}

int
libexec_native_prepare_image(const struct exec_info *e,
    struct libexec_native_image_plan *plan)
{
    Elf_Ehdr *hdr;
    Elf_Phdr *phdr;
    if (!e || !plan || elf_unpack(e->hdr, e->hdr_len, &hdr, &phdr) != OK ||
        elf_has_interpreter(e->hdr, e->hdr_len, NULL, 0) != 0 ||
        native_load_preflight(e, hdr, phdr) != OK)
        return ENOEXEC;

    /* All spans were validated above. No failing callback or allocation
     * remains: publish only checked ranges, with the exact file interval
     * (no aligned-down file read before the segment). */
    size_t count = 0;
    vir_bytes lowest = AMD64_EXEC_USER_END;
    vir_bytes highest = 0, heap_floor = 0;
    for (size_t i = 0; i < hdr->e_phnum; ++i) {
        Elf_Phdr *ph = &phdr[i];
        if (ph->p_type != PT_LOAD || !ph->p_memsz) continue;
        struct libexec_native_segment *seg = &plan->segment[count++];
        /* Preflight established every arithmetic bound. */
        (void)native_load_span(ph, e->load_offset, &seg->base, &seg->end,
            &seg->start);
        seg->file_offset = (off_t)ph->p_offset;
        seg->file_bytes = (size_t)ph->p_filesz;
        seg->prot = PROT_READ;
        if (ph->p_flags & PF_W) seg->prot |= PROT_WRITE;
        if (ph->p_flags & PF_X) seg->prot |= PROT_EXEC;
        if (seg->base < lowest) lowest = seg->base;
        if (seg->end > highest) {
            highest = seg->end;
            heap_floor = (seg->prot & PROT_WRITE) && !(seg->prot & PROT_EXEC)
                ? seg->start + (vir_bytes)ph->p_memsz : 0;
        }
    }
    plan->pc = hdr->e_entry + e->load_offset;
    plan->load_base = lowest;
    plan->heap_floor = heap_floor;
    plan->stack_high = e->stack_high & ~(uint64_t)(PAGE_SIZE - 1);
    plan->stack_low = plan->stack_high -
        ((e->stack_size + PAGE_SIZE - 1) & ~(uint64_t)(PAGE_SIZE - 1));
    plan->count = count;
    return OK;
}
#endif

int libexec_load_elf(struct exec_info *execi)
{
	Elf_Ehdr *hdr = NULL;
	Elf_Phdr *phdr = NULL;
	int e, i = 0;
	int first = 1;
	vir_bytes startv = 0, stacklow;

	assert(execi != NULL);
	assert(execi->hdr != NULL);

	if((e=elf_unpack(execi->hdr, execi->hdr_len, &hdr, &phdr)) != OK) {
		return e;
	 }

	/* this function can load the dynamic linker, but that
	 * shouldn't require an interpreter itself.
	 */
	i = elf_has_interpreter(execi->hdr, execi->hdr_len, NULL, 0);
	if(i > 0) {
	      return ENOEXEC;
	}

#if ELF_TARG_CLASS == ELFCLASS64
	if (native_load_preflight(execi, hdr, phdr) != OK) return ENOEXEC;
#endif

	execi->stack_size = roundup(execi->stack_size, PAGE_SIZE);
	execi->stack_high = rounddown(execi->stack_high, PAGE_SIZE);
	stacklow = execi->stack_high - execi->stack_size;

	assert(execi->copymem);
	assert(execi->clearmem);
	assert(execi->allocmem_prealloc_cleared);
	assert(execi->allocmem_prealloc_junk);
	assert(execi->allocmem_ondemand);

	for (i = 0; i < hdr->e_phnum; i++) {
		Elf_Phdr *ph = &phdr[i];
		/* Check file intervals without wrapping or narrowing before clearing. */
		if(execi->filesize < 0 ||
		   ph->p_offset > (uint64_t)execi->filesize ||
		   ph->p_filesz > (uint64_t)execi->filesize - ph->p_offset) {
			return ENOEXEC;
		}
	}

#if ELF_TARG_CLASS == ELFCLASS64
	if (execi->clearproc) {
		e=execi->clearproc(execi);
		if (e!=OK) return e;
	}
#else
	if(execi->clearproc) execi->clearproc(execi);
#endif

	for (i = 0; i < hdr->e_phnum; i++) {
		vir_bytes seg_membytes, page_offset, p_vaddr, vaddr;
		vir_bytes chunk, vfileend, vmemend;
#if ELF_TARG_CLASS == ELFCLASS64
		vir_bytes foffset, fbytes;
#else
		off_t foffset, fbytes;
#endif
		Elf_Phdr *ph = &phdr[i];
		int try_mmap = 1;
		u16_t clearend = 0;
		int pagechunk;
		int mmap_prot = PROT_READ;

#if ELF_DEBUG
			printf("libexec: -------------------\n");
			printf("libexec: phdr %x (%d)\n", (uint32_t)ph, i);
#endif
		if(!(ph->p_flags & PF_R)) {
			printf("libexec: warning: unreadable segment\n");
		}

		if(ph->p_flags & PF_W) {
			mmap_prot |= PROT_WRITE;
#if ELF_DEBUG
			printf("libexec: adding PROT_WRITE\n");
#endif
		} else {
#if ELF_DEBUG
			printf("libexec: not adding PROT_WRITE\n");
#endif
		}

#if ELF_TARG_CLASS == ELFCLASS64
		if (ph->p_flags & PF_X) mmap_prot |= PROT_EXEC;
        if (!ph->p_filesz) try_mmap = 0;
#endif
		if (ph->p_type != PT_LOAD || ph->p_memsz == 0) continue;

		if((ph->p_vaddr % PAGE_SIZE) != (ph->p_offset % PAGE_SIZE)) {
			printf("libexec: unaligned ELF program?\n");
			try_mmap = 0;
		}

		if(!execi->memmap) {
			try_mmap = 0;
		}

		foffset = ph->p_offset;
		fbytes = ph->p_filesz;
		vaddr = p_vaddr = ph->p_vaddr + execi->load_offset;
		seg_membytes = ph->p_memsz;

		page_offset = vaddr % PAGE_SIZE;
		vaddr -= page_offset;
#if ELF_TARG_CLASS == ELFCLASS64
		if (try_mmap) foffset -= page_offset;
#else
		foffset -= page_offset;
#endif
		seg_membytes += page_offset;
		fbytes += page_offset;
		vfileend  = p_vaddr + ph->p_filesz;

		/* if there's usable memory after the file end, we have
		 * to tell VM to clear the memory part of the page when it's
		 * mapped in
		 */
		if((pagechunk = (vfileend % PAGE_SIZE))
			&& ph->p_filesz < ph->p_memsz) {
			clearend = PAGE_SIZE - pagechunk;
		}

		seg_membytes = roundup(seg_membytes, PAGE_SIZE);
		fbytes = roundup(fbytes, PAGE_SIZE);

		if(first || startv > vaddr) startv = vaddr;
		first = 0;

		if ((ph->p_flags & PF_X) != 0 && execi->text_size < seg_membytes)
			execi->text_size = seg_membytes;
		else
			execi->data_size = seg_membytes;

		if(try_mmap && execi->memmap(execi, vaddr, fbytes, foffset, clearend, mmap_prot) == OK) {
#if ELF_DEBUG
			printf("libexec: mmap 0x%lx-0x%llx done, clearend 0x%x\n",
				vaddr, vaddr+fbytes, clearend);
#endif

			if(seg_membytes > fbytes) {
				vir_bytes rem_mem = seg_membytes - fbytes;
				vir_bytes remstart = vaddr + fbytes;
				if(execi->allocmem_ondemand(execi,
					remstart, rem_mem) != OK) {
					printf("libexec: mmap extra mem failed\n");
#if ELF_TARG_CLASS == ELFCLASS64
					if(execi->clearproc) execi->clearproc(execi);
#endif
					return ENOMEM;
				}
#if ELF_DEBUG
				else printf("libexec: allocated 0x%lx-0x%lx\n",

					remstart, remstart+rem_mem);
#endif
			}
		} else {
			/* make us some memory */
			if(execi->allocmem_prealloc_junk(execi, vaddr, seg_membytes) != OK) {
				if(execi->clearproc) execi->clearproc(execi);
				return ENOMEM;
			}

#if ELF_DEBUG
			printf("libexec: mmapped 0x%lx-0x%lx\n", vaddr, vaddr+seg_membytes);
#endif

			/* Copy executable section into it */
#if ELF_TARG_CLASS == ELFCLASS64
			if(ph->p_filesz && execi->copymem(execi, ph->p_offset, p_vaddr, ph->p_filesz) != OK) {
#else
			if(execi->copymem(execi, ph->p_offset, p_vaddr, ph->p_filesz) != OK) {
#endif
				if(execi->clearproc) execi->clearproc(execi);
				return ENOMEM;
			}

#if ELF_DEBUG
			printf("libexec: copied 0x%lx-0x%lx\n", p_vaddr, p_vaddr+ph->p_filesz);
#endif

			/* Clear remaining bits */
			vmemend = vaddr + seg_membytes;
			if((chunk = p_vaddr - vaddr) > 0) {
#if ELF_DEBUG
				printf("libexec: start clearing 0x%lx-0x%lx\n", vaddr, vaddr+chunk);
#endif
#if ELF_TARG_CLASS == ELFCLASS64
				if(execi->clearmem(execi, vaddr, chunk) != OK) {
					if(execi->clearproc) execi->clearproc(execi);
					return ENOMEM;
				}
#else
				execi->clearmem(execi, vaddr, chunk);
#endif
			}
	
			if((chunk = vmemend - vfileend) > 0) {
#if ELF_DEBUG
				printf("libexec: end clearing 0x%lx-0x%lx\n", vfileend, vfileend+chunk);
#endif
#if ELF_TARG_CLASS == ELFCLASS64
				if(execi->clearmem(execi, vfileend, chunk) != OK) {
					if(execi->clearproc) execi->clearproc(execi);
					return ENOMEM;
				}
#else
				execi->clearmem(execi, vfileend, chunk);
#endif
			}
		}
	}

	/* Make it a stack */
	if(execi->allocmem_ondemand(execi, stacklow, execi->stack_size) != OK) {
		if(execi->clearproc) execi->clearproc(execi);
		return ENOMEM;
	}

#if ELF_DEBUG
	printf("libexec: stack mmapped 0x%lx-0x%lx\n", stacklow, stacklow+execi->stack_size);
#endif

	/* record entry point and lowest load vaddr for caller */
	execi->pc = hdr->e_entry + execi->load_offset;
	execi->load_base = startv;

	return OK;
}

