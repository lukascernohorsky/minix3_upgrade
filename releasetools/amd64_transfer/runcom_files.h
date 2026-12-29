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
