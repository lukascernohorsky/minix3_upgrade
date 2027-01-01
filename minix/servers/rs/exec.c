#include "inc.h"
#include <assert.h>
#include <sys/exec.h>
#include <libexec.h>
#include <machine/vmparam.h>

static int do_exec(int proc_e, char *exec, size_t exec_len, char *progname,
	char *frame, int frame_len, vir_bytes ps_str);
static int exec_restart(int proc_e, int result, vir_bytes pc, vir_bytes ps_str);
static int read_seg(struct exec_info *execi, off_t off,
        vir_bytes seg_addr, size_t seg_bytes);

/* Array of loaders for different object formats */
static struct exec_loaders {
	libexec_exec_loadfunc_t load_object;
} const exec_loaders[] = {
	{ libexec_load_elf },
	{ NULL }
};

#if defined(__x86_64__) && defined(__LP64__)
/* Validate the static native image without allocating a child or executing
 * any loader callback. Use exactly the existing RS loader's parameters. */
int
rs_native_preflight_exec(char *exec, size_t exec_len)
{
    struct exec_info execi;
    static struct libexec_native_image_plan plan;
    int r;

    if (!exec || !exec_len || (uintmax_t)exec_len > INT64_MAX) return EINVAL;
    memset(&execi, 0, sizeof(execi));
    execi.stack_high = minix_get_user_sp();
    execi.stack_size = DEFAULT_STACK_LIMIT;
    execi.hdr = exec;
    execi.filesize = execi.hdr_len = exec_len;
    memset(&plan, 0, sizeof(plan));
    r = libexec_native_prepare_image(&execi, &plan);
    memset(&plan, 0, sizeof(plan));
    return r;
}
#endif

int srv_execve(int proc_e, char *exec, size_t exec_len, char *progname,
	char **argv, char **envp)
{
	size_t frame_size = 0;	/* Size of the new initial stack. */
	int argc = 0;		/* Argument count. */
	int envc = 0;		/* Environment count */
	char overflow = 0;	/* No overflow yet. */
	char *frame;
	struct ps_strings *psp;
	minix_stack_ptr_t vsp = 0;	/* (virtual) Stack pointer in new address space. */

	int r;

	if (!exec || !exec_len || (uintmax_t)exec_len > INT64_MAX ||
	    !progname || !argv || !argv[0]) return EINVAL;
	minix_stack_params(argv[0], argv, envp, &frame_size, &overflow,
		&argc, &envc);

	/* RS returns MINIX status codes to its caller, not libc's -1/errno.
	 * Bound the stack before the int-sized internal loader argument. */
	if (overflow || !frame_size || frame_size > ARG_MAX ||
	    frame_size > INT_MAX) return E2BIG;

	/* This is RS's own temporary buffer, not the child's address space.
	 * Leave management of RS's heap to its allocator on every outcome. */
	if ((frame = malloc(frame_size)) == NULL) return ENOMEM;

	minix_stack_fill(argv[0], argc, argv, envc, envp, frame_size, frame,
		&vsp, &psp);

	r = do_exec(proc_e, exec, exec_len, progname, frame, frame_size,
		vsp + ((char *)psp - frame));

	free(frame);

	return r;
}


static int do_exec(int proc_e, char *exec, size_t exec_len, char *progname,
	char *frame, int frame_len, vir_bytes ps_str)
{
	int r;
	vir_bytes vsp;
	struct exec_info execi;
	int i;

	memset(&execi, 0, sizeof(execi));

	execi.stack_high = minix_get_user_sp();
	execi.stack_size = DEFAULT_STACK_LIMIT;
	execi.proc_e = proc_e;
	execi.hdr = exec;
	execi.filesize = execi.hdr_len = exec_len;
	strncpy(execi.progname, progname, PROC_NAME_LEN-1);
	execi.progname[PROC_NAME_LEN-1] = '\0';
	execi.frame_len = frame_len;

	/* callback functions and data */
	execi.copymem = read_seg;
	execi.clearproc = libexec_clearproc_vm_procctl;
	execi.clearmem = libexec_clear_sys_memset;
	execi.allocmem_prealloc_cleared = libexec_alloc_mmap_prealloc_cleared;
	execi.allocmem_prealloc_junk = libexec_alloc_mmap_prealloc_junk;
	execi.allocmem_ondemand = libexec_alloc_mmap_ondemand;

	for(i = 0; exec_loaders[i].load_object != NULL; i++) {
	    r = (*exec_loaders[i].load_object)(&execi);
	    /* Loaded successfully, so no need to try other loaders */
	    if (r == OK) break;
	}

	/* No exec loader could load the object */
	if (r != OK) {
	    printf("RS: do_exec: loading error %d\n", r);
	    return r;
	}

	/* Inform PM */
        if((r = libexec_pm_newexec(execi.proc_e, &execi)) != OK)
		return r;

	/* Patch up stack and copy it from RS to new core image. */
	vsp = execi.stack_high - frame_len;
	r = sys_datacopy(SELF, (vir_bytes) frame,
		proc_e, (vir_bytes) vsp, (phys_bytes)frame_len);
	if (r != OK) {
		printf("do_exec: copying out new stack failed: %d\n", r);
		exec_restart(proc_e, r, execi.pc, ps_str);
		return r;
	}

	return exec_restart(proc_e, OK, execi.pc, ps_str);
}

/*===========================================================================*
 *				exec_restart				     *
 *===========================================================================*/
static int exec_restart(int proc_e, int result, vir_bytes pc, vir_bytes ps_str)
{
	int r;
	message m;

	memset(&m, 0, sizeof(m));
	m.m_type = PM_EXEC_RESTART;
	m.m_rs_pm_exec_restart.endpt = proc_e;
	m.m_rs_pm_exec_restart.result = result;
	m.m_rs_pm_exec_restart.pc = pc;
	m.m_rs_pm_exec_restart.ps_str = ps_str;

	r = ipc_sendrec(PM_PROC_NR, &m);
	if (r != OK)
		return r;

	return m.m_type;
}

/*===========================================================================*
 *                             read_seg                                     *
 *===========================================================================*/
static int read_seg(
struct exec_info *execi,       /* various data needed for exec */
off_t off,                     /* offset in file */
vir_bytes seg_addr,            /* address to load segment */
size_t seg_bytes           /* how much is to be transferred? */
)
{
/*
 * The byte count on read is usually smaller than the segment count, because
 * a segment is padded out to a click multiple, and the data segment is only
 * partially initialized.
 */

  int r;

  if (off < 0 || (uintmax_t)off > execi->hdr_len ||
      seg_bytes > execi->hdr_len - (size_t)off) return ENOEXEC;
  if (!seg_bytes) return OK;
  if((r= sys_datacopy(SELF, ((vir_bytes)execi->hdr)+off,
  	execi->proc_e, seg_addr, seg_bytes)) != OK) {
	printf("RS: exec read_seg: copy 0x%x bytes into %i at 0x%08lx failed: %i\n",
		(int) seg_bytes, execi->proc_e, seg_addr, r);
  }
  return r;
}
