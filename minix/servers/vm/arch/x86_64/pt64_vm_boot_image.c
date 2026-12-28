#include "pt64_vm_boot_image.h"
#include "boot_module_source.h"
#include <sys/mman.h>
#include <lib.h>
#include <sys/exec.h>
#include <minix/com.h>
#include <minix/const.h>
#include <limits.h>
#include <string.h>

/* Ensure the whole eager load can fit before touching a single frame.
 * Missing paths are admitted; existing leaves or inconsistent owned
 * tables must never be replaced by a boot image. */
static int
check_span(const pt_t *pt, vir_bytes base, vir_bytes end, size_t *count,
    size_t capacity)
{
    size_t pages = (end - base) / VM_PT64_PAGE_SIZE;
    if (pages > capacity - *count) return ENOMEM;
    for (vir_bytes va = base; va < end; va += VM_PT64_PAGE_SIZE) {
        struct vm_pt64_mapping existing;
        enum vm_pt64_status status = vm_pt64_lookup(&pt->pt_tree, va,
            &existing);
        if (status != VM_PT64_MISSING)
            return status == VM_PT64_OK ? EEXIST : EFAULT;
    }
    *count += pages;
    return OK;
}

static int
rollback(pt_t *pt, const struct pt64_vm_boot_ops *ops, void *ctx,
    const struct pt64_vm_boot_page *pages, size_t used)
{
    while (used) {
        const struct pt64_vm_boot_page *page = &pages[--used];
        struct vm_pt64_mapping old;
        /* Never release a frame unless the matching leaf was detached. */
        if (vm_pt64_lookup(&pt->pt_tree, page->va, &old) != VM_PT64_OK ||
            old.phys != page->phys || old.prot != page->prot ||
            vm_pt64_unmap(&pt->pt_tree, page->va, &old) != VM_PT64_OK)
            return EFAULT;
        ops->release(ctx, page->phys);
    }
    return OK;
}

struct boot_frame {
    const char *bytes;
    size_t size;
    vir_bytes sp;
};

static int
populate(pt_t *pt, const struct pt64_vm_boot_ops *ops, void *ctx,
    const struct libexec_native_segment *seg, unsigned prot,
    const struct boot_frame *frame, struct pt64_vm_boot_page *pages, size_t *used)
{
    for (vir_bytes va = seg->base; va < seg->end; va += VM_PT64_PAGE_SIZE) {
        phys_bytes phys;
        unsigned char *alias;
        if (ops->alloc(ctx, &phys, &alias) != OK) return ENOMEM;
        /* Alloc's success contract supplies a writable, owned page. */
        if (!alias) {
            ops->release(ctx, phys);
            return EFAULT;
        }
        for (size_t i = 0; i < VM_PT64_PAGE_SIZE; ++i) alias[i] = 0;
        vir_bytes from = va > seg->start ? va : seg->start;
        vir_bytes file_end = seg->start + seg->file_bytes;
        vir_bytes page_end = va + VM_PT64_PAGE_SIZE;
        vir_bytes to = page_end < file_end ? page_end : file_end;
        int result = OK;
        if (to > from)
            result = ops->read(ctx, seg->file_offset + (off_t)(from - seg->start),
                alias + (from - va), to - from);
        if (frame) {
            vir_bytes first = va > frame->sp ? va : frame->sp;
            vir_bytes last = frame->sp + frame->size;
            if (page_end < last) last = page_end;
            for (vir_bytes p = first; p < last; ++p)
                alias[p - va] = (unsigned char)frame->bytes[p - frame->sp];
        }
        /* Remove the writable alias even on a failed read. No target
         * mapping exists yet, in particular no writable+executable leaf. */
        int alias_status = ops->end_write(ctx, phys, alias);
        if (alias_status != OK) return alias_status; /* retain mapped frame; caller quarantines */
        if (result != OK) {
            ops->release(ctx, phys);
            return result;
        }
        enum vm_pt64_status mapped = vm_pt64_map(&pt->pt_tree, va, phys, prot);
        if (mapped != VM_PT64_OK) {
            ops->release(ctx, phys);
            return mapped == VM_PT64_NOMEM ? ENOMEM : EFAULT;
        }
        pages[(*used)++] = (struct pt64_vm_boot_page){va, phys, prot};
    }
    return OK;
}

/* Validate the static exec frame copied from the originating process.
 * No pointer in it is a server pointer. Require the exact libc layout
 * and static (empty) auxiliary vector before allocating any frame. */
static int
validate_exec_frame(const char *bytes, size_t size, vir_bytes psaddr,
    const struct libexec_native_image_plan *plan, struct boot_frame *frame)
{
    if (!bytes || size<3*sizeof(vir_bytes)+sizeof(struct ps_strings) ||
        size>ARG_MAX || (size&15) || size>plan->stack_high-plan->stack_low)
        return EINVAL;
    vir_bytes sp=plan->stack_high-size;
    if (psaddr<sp || psaddr>plan->stack_high-sizeof(struct ps_strings) ||
        (psaddr&(sizeof(vir_bytes)-1))) return EINVAL;
    size_t ps_off=psaddr-sp;
    struct ps_strings ps;
    memcpy(&ps,bytes+ps_off,sizeof(ps));
    if (ps.ps_nargvstr<0 || ps.ps_nenvstr<0) return EINVAL;
    size_t argc=(size_t)ps.ps_nargvstr, envc=(size_t)ps.ps_nenvstr;
    if (ps_off<3*sizeof(vir_bytes) ||
        argc>ps_off/sizeof(vir_bytes)-3 ||
        envc>ps_off/sizeof(vir_bytes)-3-argc) return EINVAL;
    size_t words=argc+envc+3, vec_bytes=words*sizeof(vir_bytes);
    const size_t reserved=PMEF_AUXVECTORS*sizeof(AuxInfo)+PMEF_EXECNAMELEN1;
    if (reserved>ps_off-vec_bytes ||
        (vir_bytes)ps.ps_argvstr!=sp+sizeof(vir_bytes) ||
        (vir_bytes)ps.ps_envstr!=sp+(argc+2)*sizeof(vir_bytes)) return EINVAL;
    vir_bytes word;
    memcpy(&word,bytes,sizeof(word));
    if (word!=argc) return EINVAL;
    for (size_t i=1;i<words;++i) {
        memcpy(&word,bytes+i*sizeof(word),sizeof(word));
        if (i==argc+1 || i==words-1) {
            if (word) return EINVAL;
        } else {
            if (word<sp+vec_bytes+reserved || word>=psaddr ||
                !memchr(bytes+(word-sp),0,(size_t)(psaddr-word))) return EINVAL;
        }
    }
    for (size_t i=vec_bytes;i<vec_bytes+reserved;++i)
        if (bytes[i]) return EINVAL;
    *frame=(struct boot_frame){bytes,size,sp};
    return OK;
}

static int
load_boot_image(pt_t *pt, const struct exec_info *execi,
    const struct pt64_vm_boot_ops *ops, void *ctx,
    struct libexec_native_image_plan *plan, struct pt64_vm_boot_page *pages,
    size_t capacity, char * const *argv, char * const *envp,
    char *scratch, size_t scratch_capacity,
    struct pt64_vm_boot_image *image, vir_bytes *sp_out, vir_bytes *ps_out,
    size_t heap_bytes, struct pt64_vm_boot_heap *heap_out,
    const char *exec_frame, size_t exec_frame_size, vir_bytes exec_ps)
{
    if (!pt || pt->state != PT64_VM_INACTIVE) return EBUSY;
    if (!execi || !ops || !ops->alloc || !ops->end_write || !ops->release ||
        !ops->read || !plan || !pages || !image || !capacity ||
        capacity > PT64_VM_BOOT_MAX_PAGES) return EINVAL;
    int r = libexec_native_prepare_image(execi, plan);
    if (r != OK) return r;
    size_t count = 0;
    for (size_t i = 0; i < plan->count; ++i) {
        r = check_span(pt, plan->segment[i].base, plan->segment[i].end,
            &count, capacity);
        if (r != OK) return r;
    }
    r = check_span(pt, plan->stack_low, plan->stack_high, &count, capacity);
    if (r != OK) return r;
    struct pt64_vm_boot_heap heap = {0, 0};
    vir_bytes heap_base = 0;
    if (heap_bytes) {
        if (!heap_out || (heap_bytes & (VM_PT64_PAGE_SIZE-1))) return EINVAL;
        if (plan->heap_floor) {
            /* The preflight has checked all image endpoints. Keep a
             * whole unmapped guard page before the initial stack. */
            heap_base = (plan->heap_floor+VM_PT64_PAGE_SIZE-1) &
                ~(vir_bytes)(VM_PT64_PAGE_SIZE-1);
            if (heap_base>=plan->stack_low ||
                plan->stack_low-heap_base<=VM_PT64_PAGE_SIZE ||
                heap_bytes>plan->stack_low-heap_base-VM_PT64_PAGE_SIZE)
                return ENOMEM;
            heap.floor=plan->heap_floor;
            heap.limit=heap_base+heap_bytes;
            r=check_span(pt,heap_base,heap.limit,&count,capacity);
            if (r!=OK) return r;
        }
    }

    struct boot_frame frame = { .size = 0 };
    vir_bytes psaddr = 0;
    if (exec_frame) {
        if (!sp_out || !ps_out || argv || envp || scratch || scratch_capacity)
            return EINVAL;
        r=validate_exec_frame(exec_frame,exec_frame_size,exec_ps,plan,&frame);
        if (r!=OK) return r;
        psaddr=exec_ps;
    } else if (sp_out) {
        r = minix_stack_build_at(argv, envp, plan->stack_low,
            plan->stack_high, scratch, scratch_capacity, &frame.sp,
            &frame.size, &psaddr);
        /* libc reports positive errno; system services use negative errno. */
        if (r != 0) return -r;
        frame.bytes = scratch;
    }
    size_t used = 0;
    for (size_t i = 0; i < plan->count; ++i) {
        const struct libexec_native_segment *seg = &plan->segment[i];
        unsigned prot = VM_PT64_USER;
        if (seg->prot & PROT_WRITE) prot |= VM_PT64_WRITE;
        if (seg->prot & PROT_EXEC) prot |= VM_PT64_EXEC;
        r = populate(pt, ops, ctx, seg, prot, NULL, pages, &used);
        if (r != OK) goto fail;
    }
    if (heap.limit) {
        const struct libexec_native_segment reserve = {
            heap_base, heap_base, heap.limit, 0, 0, PROT_READ | PROT_WRITE
        };
        r=populate(pt,ops,ctx,&reserve,VM_PT64_USER|VM_PT64_WRITE,
            NULL,pages,&used);
        if (r!=OK) goto fail;
    }
    const struct libexec_native_segment stack = {
        plan->stack_low, plan->stack_low, plan->stack_high, 0, 0,
        PROT_READ | PROT_WRITE
    };
    r = populate(pt, ops, ctx, &stack, VM_PT64_USER | VM_PT64_WRITE,
        sp_out ? &frame : NULL, pages, &used);
    if (r != OK) goto fail;
    *image = (struct pt64_vm_boot_image){plan->pc, plan->load_base,
        plan->stack_low, plan->stack_high, used};
    if (sp_out) {
        *sp_out = frame.sp;
        *ps_out = psaddr;
    }
    if (heap_out) *heap_out=heap;
    return OK;
fail:
    if (rollback(pt, ops, ctx, pages, used) != OK) return EFAULT;
    return r;
}

int
pt64_vm_load_boot_image(pt_t *pt, const struct exec_info *execi,
    const struct pt64_vm_boot_ops *ops, void *ctx,
    struct libexec_native_image_plan *plan, struct pt64_vm_boot_page *pages,
    size_t capacity, struct pt64_vm_boot_image *image)
{
    return load_boot_image(pt, execi, ops, ctx, plan, pages, capacity,
        NULL, NULL, NULL, 0, image, NULL, NULL, 0, NULL,NULL,0,0);
}

int
pt64_vm_load_boot_service(pt_t *pt, const struct exec_info *execi,
    const struct pt64_vm_boot_ops *ops, void *ctx,
    struct libexec_native_image_plan *plan, struct pt64_vm_boot_page *pages,
    size_t capacity, char * const *argv, char * const *envp,
    char *scratch, size_t scratch_capacity, struct pt64_vm_boot_service *service)
{
    if (!service) return EINVAL;
    struct pt64_vm_boot_service next;
    int r = load_boot_image(pt, execi, ops, ctx, plan, pages, capacity,
        argv, envp, scratch, scratch_capacity, &next.image, &next.sp,
        &next.ps_strings, 0, NULL,NULL,0,0);
    if (r == OK) *service = next;
    return r;
}

/* This is deliberately separate from root publication. Build the actual
 * ELF and caller-supplied stack in an independent inactive tree. */
int
pt64_vm_load_exec_image(pt_t *pt, const struct exec_info *execi,
    const struct pt64_vm_boot_ops *ops, void *ctx,
    struct libexec_native_image_plan *plan, struct pt64_vm_boot_page *pages,
    size_t capacity, const char *frame, size_t frame_size, vir_bytes psaddr,
    struct pt64_vm_boot_service *service)
{
    if (!service || !frame || !execi || execi->load_offset) return EINVAL;
    struct pt64_vm_boot_service next;
    int r=load_boot_image(pt,execi,ops,ctx,plan,pages,capacity,NULL,NULL,
        NULL,0,&next.image,&next.sp,&next.ps_strings,0,NULL,frame,frame_size,psaddr);
    if (r==OK) *service=next;
    return r;
}

int
pt64_vm_load_exec_image_heap(pt_t *pt, const struct exec_info *execi,
    const struct pt64_vm_boot_ops *ops, void *ctx,
    struct libexec_native_image_plan *plan, struct pt64_vm_boot_page *pages,
    size_t capacity, const char *frame, size_t frame_size, vir_bytes psaddr,
    struct pt64_vm_boot_service *service, size_t heap_bytes,
    struct pt64_vm_boot_heap *heap)
{
    if (!service || !frame || !execi || execi->load_offset || !heap ||
        !heap_bytes) return EINVAL;
    struct pt64_vm_boot_service next;
    int r=load_boot_image(pt,execi,ops,ctx,plan,pages,capacity,NULL,NULL,
        NULL,0,&next.image,&next.sp,&next.ps_strings,heap_bytes,heap,
        frame,frame_size,psaddr);
    if (r==OK) *service=next;
    return r;
}

struct boot_module_reader {
    const struct boot_image *module;
    const struct pt64_vm_boot_module_ops *ops;
    void *context;
};

static int
module_alloc(void *arg, phys_bytes *phys, unsigned char **alias)
{
    struct boot_module_reader *reader = arg;
    return reader->ops->alloc(reader->context, phys, alias);
}

static int
module_end_write(void *arg, phys_bytes phys, unsigned char *alias)
{
    struct boot_module_reader *reader = arg;
    return reader->ops->end_write(reader->context, phys, alias);
}

static void
module_release(void *arg, phys_bytes phys)
{
    struct boot_module_reader *reader = arg;
    reader->ops->release(reader->context, phys);
}

static int
module_read(void *arg, off_t offset, unsigned char *dest, size_t bytes)
{
    struct boot_module_reader *reader = arg;
    phys_bytes source;
    int r = vm_boot_module_range(reader->module, offset, bytes, &source);
    if (r != OK || !bytes) return r;
    return reader->ops->read_phys(reader->context, source, dest, bytes);
}

int
pt64_vm_load_boot_module_heap(pt_t *pt, const struct boot_image *module,
    vir_bytes stack_high, vir_bytes stack_size,
    const struct pt64_vm_boot_module_ops *ops, void *ctx,
    char *header, size_t header_capacity,
    struct libexec_native_image_plan *plan, struct pt64_vm_boot_page *pages,
    size_t capacity, char *scratch, size_t scratch_capacity,
    struct pt64_vm_boot_service *service, size_t heap_bytes,
    struct pt64_vm_boot_heap *heap)
{
    if (!pt || pt->state != PT64_VM_INACTIVE) return EBUSY;
    if (!module || !ops || !ops->alloc || !ops->end_write || !ops->release ||
        !ops->read_phys || !header || !plan || !pages || !scratch || !service ||
        !header_capacity || header_capacity > VM_PT64_PAGE_SIZE ||
        ((uintptr_t)header & (_Alignof(Elf_Ehdr) - 1)) ||
        !capacity || capacity > PT64_VM_BOOT_MAX_PAGES ||
        !module->proc_name[0] ||
        !memchr(module->proc_name, 0, sizeof(module->proc_name))) return EINVAL;
    struct exec_info ex = { .hdr = NULL };
    int r = vm_boot_module_file_size(module, &ex.filesize);
    if (r != OK) return r;
    r = vm_boot_module_header_bytes(module, header_capacity, &ex.hdr_len);
    if (r != OK) return r;
    struct boot_module_reader reader = {module, ops, ctx};
    r = module_read(&reader, 0, (unsigned char *)header, ex.hdr_len);
    if (r != OK) return r;
    ex.hdr = header;
    ex.stack_high = stack_high;
    ex.stack_size = stack_size;
    ex.proc_e = module->endpoint;
    char name[PROC_NAME_LEN];
    memcpy(name, module->proc_name, sizeof name);
    memcpy(ex.progname, name, sizeof ex.progname);
    char *argv[] = {name, NULL};
    char *envp[] = {NULL};
    const struct pt64_vm_boot_ops image_ops = {
        module_alloc, module_end_write, module_release, module_read
    };
    struct pt64_vm_boot_service next;
    r=load_boot_image(pt,&ex,&image_ops,&reader,plan,pages,capacity,
        argv,envp,scratch,scratch_capacity,&next.image,&next.sp,
        &next.ps_strings,heap_bytes,heap,NULL,0,0);
    if (r==OK) *service=next;
    return r;
}

int
pt64_vm_load_boot_module(pt_t *pt, const struct boot_image *module,
    vir_bytes stack_high, vir_bytes stack_size,
    const struct pt64_vm_boot_module_ops *ops, void *ctx,
    char *header, size_t header_capacity,
    struct libexec_native_image_plan *plan, struct pt64_vm_boot_page *pages,
    size_t capacity, char *scratch, size_t scratch_capacity,
    struct pt64_vm_boot_service *service)
{
    return pt64_vm_load_boot_module_heap(pt,module,stack_high,stack_size,ops,
        ctx,header,header_capacity,plan,pages,capacity,scratch,scratch_capacity,
        service,0,NULL);
}
