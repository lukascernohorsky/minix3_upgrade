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
/* Prepare both the static image and the exact stack frame before any child
 * or privilege is acquired. The frame remains private to RS until exec. */
void
rs_native_release_frame(struct rs_exec_frame *frame)
{
    free(frame->bytes);
    memset(frame, 0, sizeof(*frame));
}

int
rs_native_prepare_exec(char *exec, size_t exec_len, char **argv, char **envp,
    struct rs_exec_frame *frame)
{
    struct exec_info execi;
    static struct libexec_native_image_plan plan;
    size_t limit, capacity, len;
    minix_stack_ptr_t sp;
    vir_bytes ps;
    char *bytes;
    int r;

    if (!frame || frame->bytes || frame->len || frame->ps_str ||
        !exec || !exec_len || exec_len > MINIX_NATIVE_EXEC_FILE_MAX ||
        !argv || !argv[0]) return EINVAL;
    memset(&execi, 0, sizeof(execi));
    execi.stack_high = minix_get_user_sp();
    execi.stack_size = MINIX_NATIVE_EXEC_RUNTIME_STACK;
    execi.hdr = exec;
    execi.filesize = execi.hdr_len = exec_len;
    memset(&plan, 0, sizeof(plan));
    r = libexec_native_prepare_image(&execi, &plan);
    if (r != OK) goto done;

    /* The plan supplies the same page-aligned stack bounds as the loader.
     * Start with a small allocation; only large valid argument vectors
     * should consume the bounded native frame allowance in RS's own heap. */
    limit = MINIX_NATIVE_EXEC_STACK_MAX;
    if (limit > ARG_MAX) limit = ARG_MAX;
    if (limit > INT_MAX) limit = INT_MAX;
    if (limit > plan.stack_high - plan.stack_low)
        limit = plan.stack_high - plan.stack_low;
    capacity = limit < 4096 ? limit : 4096;
    if (!capacity) { r = E2BIG; goto done; }
    for (;;) {
        bytes = malloc(capacity);
        if (!bytes) { r = ENOMEM; goto done; }
        r = minix_stack_build_at(argv, envp, plan.stack_low,
            plan.stack_high, bytes, capacity, &sp, &len, &ps);
        /* The libc helper returns positive errno, unlike RS. */
        if (r == 0) {
            frame->bytes = bytes;
            frame->len = len;
            frame->ps_str = ps;
            break;
        }
        free(bytes);
        r = -r;
        if (r != E2BIG || capacity == limit) break;
        capacity = capacity > limit / 2 ? limit : capacity * 2;
    }
done:
    memset(&plan, 0, sizeof(plan));
    return r;
}

/* A distinct PM opcode validates metadata/capacity only. An older PM
 * returns ENOSYS; never translate this operation into srv_fork. */
int
rs_native_preflight_service(uid_t uid, gid_t gid)
{
    message m;
    memset(&m, 0, sizeof(m));
    m.m_lsys_pm_srv_fork.uid=uid;
    m.m_lsys_pm_srv_fork.gid=gid;
    int r=_taskcall(PM_PROC_NR,PM_NATIVE_RS_PREFLIGHT,&m);
    if (r==OK) {
        if (m.m_pm_lsys_srv_fork.endpt!=NONE) return EIO;
        printf("RS: native service PM preflight validated\n");
    }
    return r;
}

/* The VM receives only read grants for the exact prepared image/frame.
 * PM mediates validation but neither reserves a slot nor requests privilege.
 * The synchronous VM transaction always releases its
 * private image before returning. Revoke every allocated grant before
 * the caller can release or reuse the backing storage. */
int
rs_native_stage_service(char *exec, size_t exec_len,
    const struct rs_exec_frame *frame, uid_t uid, gid_t gid)
{
    if (!exec || !exec_len || exec_len>MINIX_NATIVE_EXEC_FILE_MAX ||
        !frame || !frame->bytes || !frame->len ||
        frame->len>MINIX_NATIVE_EXEC_STACK_MAX) return EINVAL;

    struct minix_native_exec_stage req={
        .file_grant=GRANT_INVALID,.frame_grant=GRANT_INVALID,
        .file_size=exec_len,.frame_size=frame->len,
        .stack_top=minix_get_user_sp(),.ps_strings=frame->ps_str};
    cp_grant_id_t descriptor=GRANT_INVALID;
    size_t released=0;
    int r=ENOMEM;
    req.file_grant=cpf_grant_direct(VM_PROC_NR,(vir_bytes)exec,exec_len,CPF_READ);
    if (!GRANT_VALID(req.file_grant)) goto out;
    req.frame_grant=cpf_grant_direct(VM_PROC_NR,(vir_bytes)frame->bytes,frame->len,CPF_READ);
    if (!GRANT_VALID(req.frame_grant)) goto out;
    descriptor=cpf_grant_direct(VM_PROC_NR,(vir_bytes)&req,sizeof(req),CPF_READ);
    if (!GRANT_VALID(descriptor)) goto out;
    message m;
    memset(&m,0,sizeof(m));
    /* PM now observes and validates the same dynamic slot before forwarding
     * the RS-owned read grant to VM in one synchronous request. The grant
     * still targets only VM; PM never reads the image or frame. */
    m.m9_l1=uid;
    m.m9_l2=gid;
    m.m9_l3=descriptor;
    m.m9_l4=sizeof(req);
    r=_taskcall(PM_PROC_NR,PM_NATIVE_RS_IMAGE_CHECK,&m);
    /* There is no activation receipt. Never interpret success here as
     * permission to enter the destructive legacy fork/exec path. */
    if (r==OK) r=EIO;
    else if (r==ENOTSUP) {
        if (m.m9_l1!=NONE || m.m9_l3 || m.m9_l4 || m.m9_l5 ||
            (vir_bytes)m.m9_l2>MINIX_NATIVE_RS_RELEASE_MAX_PAGES)
            r=EIO;
        else released=(size_t)m.m9_l2;
    }
out:
    if (GRANT_VALID(descriptor) && cpf_revoke(descriptor)!=0)
        panic("RS: native image descriptor revoke failed");
    if (GRANT_VALID(req.frame_grant) && cpf_revoke(req.frame_grant)!=0)
        panic("RS: native image frame revoke failed");
    if (GRANT_VALID(req.file_grant) && cpf_revoke(req.file_grant)!=0)
        panic("RS: native image file revoke failed");
    if (released) {
        printf("RS: native service PM preflight validated\n");
        printf("RS: native service PM-mediated image check confirmed\n");
        printf("RS: native service image release confirmed (%u pages)\n",
            (unsigned)released);
    }
    return r;
}

int
rs_native_exec_prepared(int proc_e, char *exec, size_t exec_len, char *progname,
    const struct rs_exec_frame *frame)
{
    if (!frame || !frame->bytes || !frame->len || frame->len > ARG_MAX ||
        frame->len > INT_MAX || !exec || !exec_len ||
        (uintmax_t)exec_len > INT64_MAX || !progname) return EINVAL;
    return do_exec(proc_e, exec, exec_len, progname, frame->bytes,
        frame->len, frame->ps_str);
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
