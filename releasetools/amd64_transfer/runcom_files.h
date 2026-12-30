/* Included only by the firmware qualification kernel. Compare the bytes
 * received by the actual shell, without changing its descriptors or IPC. */
#include <runcom_expected.h>
extern int amd64_test_script_matches(struct proc *,vir_bytes,
    const unsigned char *,size_t);

static struct script_input {
    const char *path;
    const unsigned char *data;
    size_t size, offset;
    int fd, probed;
} scripts[]={
    {"/etc/rc",script_rc,sizeof(script_rc),0,-1,0},
    {"/etc/rc.subr",script_subr,sizeof(script_subr),0,-1,0},
    {"/etc/rc.conf",script_conf,sizeof(script_conf),0,-1,0}
};
static struct script_input *pending_script;
static int scripts_failed, scripts_pipe, script_dup;
static vir_bytes script_buffer;
static size_t script_requested;

static void
script_request(const message *m)
{
    pending_script=NULL;
    script_dup=0;
    for (unsigned i=0;i<sizeof(scripts)/sizeof(scripts[0]);i++) {
        struct script_input *s=&scripts[i];
        if (m->m_type==VFS_OPEN && m->m_lc_vfs_path.len==strlen(s->path)+1 &&
            (m->m_lc_vfs_path.flags&O_ACCMODE)==O_RDONLY &&
            !memcmp(s->path,m->m_lc_vfs_path.buf,strlen(s->path)+1)) {
            if (s->probed || s->fd>=0) scripts_failed=1;
            pending_script=s;
        } else if (s->fd>=0) {
            if (m->m_type==VFS_READ && m->m_lc_vfs_readwrite.fd==s->fd) {
                pending_script=s;
                script_requested=m->m_lc_vfs_readwrite.len;
                script_buffer=m->m_lc_vfs_readwrite.buf;
            } else if (m->m_type==VFS_FCNTL && m->m_lc_vfs_fcntl.fd==s->fd &&
                (m->m_lc_vfs_fcntl.cmd==F_DUPFD ||
                 m->m_lc_vfs_fcntl.cmd==F_DUPFD_CLOEXEC)) {
                pending_script=s;
                script_dup=1;
            } else if (m->m_type==VFS_CLOSE && m->m_lc_vfs_close.fd==s->fd)
                s->fd=-1;
        }
    }
}

static void
script_reply(struct proc *user,int op,int result)
{
    struct script_input *s=pending_script;
    pending_script=NULL;
    if (scripts_failed) return;
    if (op==VFS_PIPE2 && result==OK) {
        for (unsigned i=0;i<sizeof(scripts)/sizeof(scripts[0]);i++)
            if (scripts[i].offset!=scripts[i].size) return;
        scripts_pipe=1;
        direct_print("NATIVE: REAL SHELL STARTUP PIPE OK\n");
    }
    if (!s) return;
    if (result<0) { scripts_failed=1; return; }
    if (op==VFS_OPEN || script_dup) {
        s->fd=result;
        return;
    }
    size_t n=(size_t)result;
    if (!n) {
        if (s->offset!=s->size) scripts_failed=1;
        return;
    }
    if (n>script_requested || n>s->size-s->offset ||
        !amd64_test_script_matches(user,script_buffer,s->data+s->offset,n)) {
        scripts_failed=1;
        return;
    }
    if (!s->probed) {
        /* The shell rewinds after its ELF probe. Count the body once. */
        if (n!=4 || script_requested!=4) scripts_failed=1;
        s->probed=1;
        return;
    }
    s->offset+=n;
    if (s->offset==s->size) {
        direct_print("NATIVE: REAL SHELL VERIFIED ");
        direct_print(s->path);
        direct_print("\n");
    }
}

/* PM serializes VM_EXIT. A wait reply alone does not establish that the
 * kernel and VM have both released the child's address space. */
static struct runcom_child {
    endpoint_t endpoint;
    int pid, forked, waited, released;
} pipeline[2];
static struct runcom_child *exiting_child;
static unsigned pipeline_count;
static int pipeline_done;
/* Observe independent real user images only; this does not change PM,
 * VM, execution or the actual runcom scripts. */
static struct runcom_exec_observation {
    endpoint_t endpoint;
    phys_bytes root;
    int pending;
    int getty_entered, login_reexec, login_entered, auth_shell_reexec;
} runcom_execs[NR_PROCS];
static unsigned runcom_exec_completed;
static endpoint_t runcom_first_exec=NONE;
#ifdef MINIX_AMD64_RUNCOM_EXIT_CHECK
static int shell_exit_pending, shell_released;
#ifdef MINIX_AMD64_RUNCOM_INIT_WAIT_CHECK
#include "runcom_wait.h"
static struct runcom_wait_observation init_runcom_wait;
#define RUNCOM_COMPLETE (shell_released && init_runcom_wait.complete && \
    runcom_exec_completed>=2)
#else
#define RUNCOM_COMPLETE shell_released
#endif
#else
#define RUNCOM_COMPLETE pipeline_done
#endif

static void
observe_pipeline(struct proc *p, const message *m, int op)
{
    if (!scripts_pipe || pipeline_done) return;
    if (p==proc_addr(VFS_PROC_NR) && m->m_source==PM_PROC_NR &&
        m->m_type==VFS_PM_FORK && m->VFS_PM_PENDPT==init_fork_child &&
        pipeline_count<2 && m->VFS_PM_CPID>1) {
        struct runcom_child *c=&pipeline[pipeline_count++];
        c->endpoint=m->VFS_PM_ENDPT;
        c->pid=m->VFS_PM_CPID;
        if (pipeline_count==2 && (pipeline[0].pid==c->pid ||
            pipeline[0].endpoint==c->endpoint)) panic("duplicate pipeline child");
    }
    if (exiting_child && p==proc_addr(PM_PROC_NR) && m->m_source==VM_PROC_NR) {
        if (m->m_type!=OK) panic("pipeline VM_EXIT failed");
        exiting_child->released=1;
        exiting_child=NULL;
    }
    for (unsigned i=0;i<pipeline_count;i++) {
        struct runcom_child *c=&pipeline[i];
        if (p==proc_addr(VM_PROC_NR) && m->m_source==PM_PROC_NR &&
            m->m_type==VM_EXIT && m->VME_ENDPOINT==c->endpoint) {
            if (exiting_child || c->released) panic("duplicate pipeline VM_EXIT");
            exiting_child=c;
        }
        if (p->p_endpoint!=init_fork_child || m->m_source!=PM_PROC_NR ||
            m->m_type!=c->pid) continue;
        if (op==PM_FORK) c->forked=1;
        if (op==PM_WAIT4 && c->forked && !c->waited) {
            c->waited=1;
            direct_print("NATIVE: SHELL WAIT STATUS 0x");
            rs_hex32((uint32_t)m->m_pm_lc_wait4.status);
            direct_print("\n");
        }
    }
    if (pipeline[0].released && pipeline[1].released &&
        pipeline[0].waited && pipeline[1].waited) {
        pipeline_done=1;
        direct_print("NATIVE: REAL SHELL TWO CHILDREN REAPED\n");
    }
}
