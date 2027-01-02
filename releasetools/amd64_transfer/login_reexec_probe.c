/* Host-only disposable guest console qualification. Default reexec
 * sends one username; explicit auth uses only a generated bootqa fixture. */
#define _POSIX_C_SOURCE 200809L
#include <sys/socket.h>
#include <sys/un.h>
#include <ctype.h>
#include <errno.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <fcntl.h>
#include <sys/stat.h>

struct prompt_scan {
    char line[128];
    size_t used;
    int overflow,sent;
};

static int login_prompt(struct prompt_scan *s,unsigned char c)
{
    if (c=='\r' || c=='\n') {
        s->used=0;
        s->overflow=0;
        return 0;
    }
    if (s->sent || s->overflow) return 0;
    if (s->used==sizeof(s->line)) {
        s->overflow=1;
        return 0;
    }
    s->line[s->used++]=(char)c;
    if (s->used<6 || memcmp(s->line+s->used-6,"login:",6)) return 0;
    size_t n=s->used-6;
    if (!n) return 1;
    if (s->line[n-1]!=' ') return 0;
    for (size_t j=0;j+1<n;++j)
        if (!isalnum((unsigned char)s->line[j]) && s->line[j]!='.' &&
            s->line[j]!='_' && s->line[j]!='-') return 0;
    return n>1;
}

/* The optional authentication phase only accepts the isolated bootqa
 * fixture's ordinary prompts, then runs the read-only identity command.
 * It never logs the raw serial stream after supplying the password. */
struct auth_scan {
    char line[128];
    size_t used;
    int overflow,step,extended,archive;
    unsigned archive_phase,archive_cause,rng_absent,mmap_failure,mfs_after_mmap_failure;
    unsigned mmap_stage,mmap_errno,mmap_exit;
};
enum auth_event { AUTH_NONE, AUTH_PASSWORD, AUTH_ID, AUTH_DONE,
    AUTH_ARCHIVE_START, AUTH_ARCHIVE_PHASE, AUTH_ARCHIVE_FAILED, AUTH_BASE_PHASE,
    AUTH_ARCHIVE_CAUSE, AUTH_MMAP_FAILURE, AUTH_MFS_AFTER_MMAP_FAILURE,
    AUTH_MMAP_STAGE, AUTH_MMAP_ERRNO, AUTH_MMAP_EXIT };
/* Only these fixed whole-line receipts may enter the retained auth log. */
static const char *const archive_phases[]={"ARCHIVEQA_START","ARCHIVEQA_HOME_OK",
    "ARCHIVEQA_PAYLOAD_OK","ARCHIVEQA_TAR_OK","ARCHIVEQA_GZIP_OK",
    "ARCHIVEQA_RNG_NODE_PRESENT","ARCHIVEQA_DECODE_START","ARCHIVEQA_DECODE_SIZE_OK",
    "ARCHIVEQA_LIST_START","ARCHIVEQA_LIST_OK","ARCHIVEQA_RESTORE_START","ARCHIVEQA_PLAIN_OK",
    "ARCHIVEQA_PAX_Z_OK","ARCHIVEQA_COMPARE_OK","ARCHIVEQA_PRINTF_OK","ARCHIVEQA_EXEC_OK","ARCHIVEQA_OK"};
static const char *const installer_phases[]={"ARCHIVEQA_START","ARCHIVEQA_HOME_OK",
    "ARCHIVEQA_FILE_MMAP_OK","ARCHIVEQA_INSTALL_MFS_OK","ARCHIVEQA_OK"};
static const char *const mmap_failures[]={
    "ARCHIVEQA_FILE_MMAP_FAILED_SHARED","ARCHIVEQA_FILE_MMAP_FAILED_PRIVATE",
    "ARCHIVEQA_FILE_MMAP_FAILED_WRITE","ARCHIVEQA_FILE_MMAP_FAILED_LIFECYCLE",
    "ARCHIVEQA_FILE_MMAP_FAILED_PAGESIZE",
    "ARCHIVEQA_FILE_MMAP_FAILED_ALLOC",
    "ARCHIVEQA_FILE_MMAP_FAILED_CREATE",
    "ARCHIVEQA_FILE_MMAP_FAILED_IO_WRITE",
    "ARCHIVEQA_FILE_MMAP_FAILED_FSYNC",
    "ARCHIVEQA_FILE_MMAP_FAILED_CLOSE",
    "ARCHIVEQA_FILE_MMAP_FAILED_OPEN",
    "ARCHIVEQA_FILE_MMAP_FAILED_CLOSE_LIVE",
    "ARCHIVEQA_FILE_MMAP_FAILED_UNMAP",
    "ARCHIVEQA_FILE_MMAP_FAILED_EMPTY_LOG","ARCHIVEQA_FILE_MMAP_FAILED_OTHER"};
static const char *const mmap_stages[]={
    "ARCHIVEQA_FILE_MMAP_STAGE_PAGE_SIZE",
    "ARCHIVEQA_FILE_MMAP_STAGE_ALLOC",
    "ARCHIVEQA_FILE_MMAP_STAGE_CREATE",
    "ARCHIVEQA_FILE_MMAP_STAGE_WRITE_FIXTURE",
    "ARCHIVEQA_FILE_MMAP_STAGE_FSYNC",
    "ARCHIVEQA_FILE_MMAP_STAGE_CLOSE_FIXTURE",
    "ARCHIVEQA_FILE_MMAP_STAGE_OPEN",
    "ARCHIVEQA_FILE_MMAP_STAGE_SEEK_BEFORE",
    "ARCHIVEQA_FILE_MMAP_STAGE_SHARED_CALL",
    "ARCHIVEQA_FILE_MMAP_STAGE_SHARED_READ",
    "ARCHIVEQA_FILE_MMAP_STAGE_PEER_CALL",
    "ARCHIVEQA_FILE_MMAP_STAGE_PRIVATE_CALL",
    "ARCHIVEQA_FILE_MMAP_STAGE_PRIVATE_READ",
    "ARCHIVEQA_FILE_MMAP_STAGE_SEEK_AFTER",
    "ARCHIVEQA_FILE_MMAP_STAGE_CLOSE_LIVE",
    "ARCHIVEQA_FILE_MMAP_STAGE_READ_AFTER_CLOSE",
    "ARCHIVEQA_FILE_MMAP_STAGE_FORK_SHARED",
    "ARCHIVEQA_FILE_MMAP_STAGE_UNMAP_FIRST",
    "ARCHIVEQA_FILE_MMAP_STAGE_PEER_READ",
    "ARCHIVEQA_FILE_MMAP_STAGE_UNMAP_PEER",
    "ARCHIVEQA_FILE_MMAP_STAGE_UNMAP_SECOND",
    "ARCHIVEQA_FILE_MMAP_STAGE_SPAN_OPEN",
    "ARCHIVEQA_FILE_MMAP_STAGE_SPAN_CALL",
    "ARCHIVEQA_FILE_MMAP_STAGE_SPAN_READ_FIRST",
    "ARCHIVEQA_FILE_MMAP_STAGE_SPAN_CLOSE",
    "ARCHIVEQA_FILE_MMAP_STAGE_SPAN_UNMAP_PREFIX",
    "ARCHIVEQA_FILE_MMAP_STAGE_SPAN_READ_RETAINED",
    "ARCHIVEQA_FILE_MMAP_STAGE_SPAN_UNMAP_RETAINED",
    "ARCHIVEQA_FILE_MMAP_STAGE_COW_OPEN",
    "ARCHIVEQA_FILE_MMAP_STAGE_COW_CALL",
    "ARCHIVEQA_FILE_MMAP_STAGE_COW_READ",
    "ARCHIVEQA_FILE_MMAP_STAGE_COW_WRITE",
    "ARCHIVEQA_FILE_MMAP_STAGE_FORK_PRIVATE",
    "ARCHIVEQA_FILE_MMAP_STAGE_EXEC_PRIVATE",
    "ARCHIVEQA_FILE_MMAP_STAGE_FILE_READBACK",
    "ARCHIVEQA_FILE_MMAP_STAGE_UNMAP_PRIVATE",
    "ARCHIVEQA_FILE_MMAP_STAGE_CLEANUP",
};
/* No arbitrary guest data: parse only canonical bounded positive decimal. */
static unsigned
mmap_number(const struct auth_scan *s,const char *prefix,unsigned maximum)
{
    size_t n=strlen(prefix);
    if (s->used<=n || s->used>n+3 || memcmp(s->line,prefix,n) ||
        s->line[n]<'1' || s->line[n]>'9') return 0;
    unsigned value=0;
    for (;n<s->used;++n) {
        if (s->line[n]<'0' || s->line[n]>'9') return 0;
        value=value*10+(unsigned)(s->line[n]-'0');
    }
    return value<=maximum ? value : 0;
}
static size_t fixture_phase_count(int mode)
{
    return mode==2 ? sizeof(installer_phases)/sizeof(*installer_phases) :
        sizeof(archive_phases)/sizeof(*archive_phases);
}
static const char *fixture_phase(int mode,size_t index)
{
    return mode==2 ? installer_phases[index] : archive_phases[index];
}
/* No arbitrary guest text or status is logged, even on failure. */
static const char *const archive_causes[]={"ARCHIVEQA_CAUSE_HOME","ARCHIVEQA_CAUSE_CWD",
    "ARCHIVEQA_CAUSE_PAYLOAD_DIR","ARCHIVEQA_CAUSE_PAYLOAD_FD","ARCHIVEQA_CAUSE_PAYLOAD_CREATE",
    "ARCHIVEQA_CAUSE_PAYLOAD_REL_ONLY","ARCHIVEQA_CAUSE_PAYLOAD_TRUNC_OR_PUSH",
    "ARCHIVEQA_CAUSE_PAYLOAD_OPEN_ALL","ARCHIVEQA_CAUSE_PAYLOAD_EXIST_TRUNC",
    "ARCHIVEQA_CAUSE_PAYLOAD_APPEND_OPEN","ARCHIVEQA_CAUSE_PAYLOAD_APPEND",
    "ARCHIVEQA_CAUSE_PAYLOAD_APPEND_SIZE","ARCHIVEQA_CAUSE_PAYLOAD_OVERWRITE",
    "ARCHIVEQA_CAUSE_PAYLOAD_APPEND_COUNT","ARCHIVEQA_CAUSE_PAYLOAD_APPEND_STATUS_BYTES",
    "ARCHIVEQA_CAUSE_PAYLOAD_APPEND_STATUS_CONTENT","ARCHIVEQA_CAUSE_PAYLOAD_APPEND_PARTIAL",
    "ARCHIVEQA_CAUSE_PAYLOAD_APPEND_CAT_OPEN","ARCHIVEQA_CAUSE_PAYLOAD_APPEND_CAT",
    "ARCHIVEQA_CAUSE_PAYLOAD_APPEND_CAT_READBACK","ARCHIVEQA_CAUSE_PAYLOAD_APPEND_CAT_OK",
    "ARCHIVEQA_CAUSE_PAYLOAD_APPEND_CHILD_OK","ARCHIVEQA_CAUSE_PAYLOAD_APPEND_CAT_ADDRESS",
    "ARCHIVEQA_CAUSE_PAYLOAD_APPEND_CAT_UNSUPPORTED","ARCHIVEQA_CAUSE_PAYLOAD_APPEND_CAT_PERMISSION",
    "ARCHIVEQA_CAUSE_PAYLOAD_APPEND_CAT_IO","ARCHIVEQA_CAUSE_PAYLOAD_APPEND_CAT_SPACE",
    "ARCHIVEQA_CAUSE_PAYLOAD_APPEND_CAT_READONLY","ARCHIVEQA_CAUSE_PAYLOAD_APPEND_CAT_ARGUMENT",
    "ARCHIVEQA_CAUSE_PAYLOAD_SIZE","ARCHIVEQA_CAUSE_PAYLOAD_READ",
    "ARCHIVEQA_CAUSE_PAYLOAD_WRITE_STATUS",
    "ARCHIVEQA_CAUSE_PAX_OTHER","ARCHIVEQA_CAUSE_PAX_EXEC",
    "ARCHIVEQA_CAUSE_PAX_SIGNAL_EXIT","ARCHIVEQA_CAUSE_PAX_CWD","ARCHIVEQA_CAUSE_PAX_SIGNAL",
    "ARCHIVEQA_CAUSE_PAX_MEMORY","ARCHIVEQA_CAUSE_PAX_OPEN","ARCHIVEQA_CAUSE_PAX_STAT",
    "ARCHIVEQA_CAUSE_PAX_WRITE","ARCHIVEQA_CAUSE_PAX_USAGE","ARCHIVEQA_CAUSE_GZIP",
    "ARCHIVEQA_CAUSE_GZIP_COMPRESS","ARCHIVEQA_CAUSE_GZIP_TEST","ARCHIVEQA_CAUSE_GZIP_DECODE",
    "ARCHIVEQA_CAUSE_GZIP_EXEC","ARCHIVEQA_CAUSE_GZIP_SIGNAL_EXIT","ARCHIVEQA_CAUSE_GZIP_MEMORY",
    "ARCHIVEQA_CAUSE_GZIP_INIT","ARCHIVEQA_CAUSE_GZIP_CODEC","ARCHIVEQA_CAUSE_GZIP_STAT",
    "ARCHIVEQA_CAUSE_GZIP_OPEN","ARCHIVEQA_CAUSE_GZIP_DATA","ARCHIVEQA_CAUSE_GZIP_WRITE",
    "ARCHIVEQA_CAUSE_GZIP_READ","ARCHIVEQA_CAUSE_GZIP_FORMAT",
    "ARCHIVEQA_CAUSE_PLAIN","ARCHIVEQA_CAUSE_PAX_Z","ARCHIVEQA_CAUSE_COMPARE",
    "ARCHIVEQA_CAUSE_DECODE_SIZE","ARCHIVEQA_CAUSE_DECODE_LIST","ARCHIVEQA_CAUSE_EXTRACT_DIRS",
    "ARCHIVEQA_CAUSE_PLAIN_CWD","ARCHIVEQA_CAUSE_PAX_Z_CWD",
    "ARCHIVEQA_CAUSE_RESTORE_EXEC","ARCHIVEQA_CAUSE_RESTORE_SIGNAL","ARCHIVEQA_CAUSE_RESTORE_SIGNAL_NO_RNG_NODE",
    "ARCHIVEQA_CAUSE_RESTORE_MEMORY","ARCHIVEQA_CAUSE_RESTORE_CREATE","ARCHIVEQA_CAUSE_RESTORE_CLOSE",
    "ARCHIVEQA_CAUSE_RESTORE_RENAME","ARCHIVEQA_CAUSE_RESTORE_MODE","ARCHIVEQA_CAUSE_RESTORE_TIME",
    "ARCHIVEQA_CAUSE_RESTORE_WRITE","ARCHIVEQA_CAUSE_RESTORE_OPEN","ARCHIVEQA_CAUSE_RESTORE_DATA",
    "ARCHIVEQA_CAUSE_RESTORE_PATH","ARCHIVEQA_CAUSE_RESTORE_METADATA","ARCHIVEQA_CAUSE_RESTORE_READ",
    "ARCHIVEQA_CAUSE_RESTORE_SEEK","ARCHIVEQA_CAUSE_RESTORE_FORMAT","ARCHIVEQA_CAUSE_RESTORE_CLEANUP",
    "ARCHIVEQA_CAUSE_RESTORE_SIGNAL_SETUP","ARCHIVEQA_CAUSE_RESTORE_LOG_CREATE","ARCHIVEQA_CAUSE_RESTORE_EMPTY_LOG","ARCHIVEQA_CAUSE_RESTORE_FILE_CONTENT",
    "ARCHIVEQA_CAUSE_RESTORE_FILE_OK_STATUS","ARCHIVEQA_CAUSE_RESTORE_NO_FILE",
    "ARCHIVEQA_CAUSE_RESTORE_PROBE_CWD","ARCHIVEQA_CAUSE_RESTORE_PROBE_DIR",
    "ARCHIVEQA_CAUSE_RESTORE_PROBE_NOCLOBBER_OPEN","ARCHIVEQA_CAUSE_RESTORE_PROBE_OPEN_CLEANUP",
    "ARCHIVEQA_CAUSE_RESTORE_PROBE_CREATE_ABSENT","ARCHIVEQA_CAUSE_RESTORE_PROBE_COUNT",
    "ARCHIVEQA_CAUSE_RESTORE_PROBE_EMPTY","ARCHIVEQA_CAUSE_RESTORE_PROBE_PARTIAL",
    "ARCHIVEQA_CAUSE_RESTORE_PROBE_STATUS_BYTES","ARCHIVEQA_CAUSE_RESTORE_PROBE_STATUS_CONTENT",
    "ARCHIVEQA_CAUSE_RESTORE_EMPTY_DIAG_CLEANUP","ARCHIVEQA_CAUSE_RESTORE_PROBE_CHILD_ERROR",
    "ARCHIVEQA_CAUSE_RESTORE_PROBE_CHILD_EXEC","ARCHIVEQA_CAUSE_RESTORE_PROBE_CHILD_SIGNAL",
    "ARCHIVEQA_CAUSE_RESTORE_PROBE_CHILD_OTHER","ARCHIVEQA_CAUSE_RESTORE_EMPTY_E0_P0_L0_C0",
    "ARCHIVEQA_CAUSE_RESTORE_EMPTY_E0_P0_L0_C1","ARCHIVEQA_CAUSE_RESTORE_EMPTY_E0_P0_L1_C0",
    "ARCHIVEQA_CAUSE_RESTORE_EMPTY_E0_P0_L1_C1","ARCHIVEQA_CAUSE_RESTORE_EMPTY_E0_P1_L0_C0",
    "ARCHIVEQA_CAUSE_RESTORE_EMPTY_E0_P1_L0_C1","ARCHIVEQA_CAUSE_RESTORE_EMPTY_E0_P1_L1_C0",
    "ARCHIVEQA_CAUSE_RESTORE_EMPTY_E0_P1_L1_C1","ARCHIVEQA_CAUSE_RESTORE_EMPTY_E1_P0_L0_C0",
    "ARCHIVEQA_CAUSE_RESTORE_EMPTY_E1_P0_L0_C1","ARCHIVEQA_CAUSE_RESTORE_EMPTY_E1_P0_L1_C0",
    "ARCHIVEQA_CAUSE_RESTORE_EMPTY_E1_P0_L1_C1","ARCHIVEQA_CAUSE_RESTORE_EMPTY_E1_P1_L0_C0",
    "ARCHIVEQA_CAUSE_RESTORE_EMPTY_E1_P1_L0_C1","ARCHIVEQA_CAUSE_RESTORE_EMPTY_E1_P1_L1_C0",
    "ARCHIVEQA_CAUSE_RESTORE_EMPTY_E1_P1_L1_C1",
    "ARCHIVEQA_CAUSE_RESTORE_PROBE_CREATE","ARCHIVEQA_CAUSE_RESTORE_PROBE_MODE","ARCHIVEQA_CAUSE_RESTORE_PROBE_RENAME",
    "ARCHIVEQA_CAUSE_RESTORE_PROBE_READ","ARCHIVEQA_CAUSE_RESTORE_PROBE_CLEANUP",
    "ARCHIVEQA_CAUSE_PRINTF_RESET","ARCHIVEQA_CAUSE_PRINTF_WRITE","ARCHIVEQA_CAUSE_PRINTF_SIZE","ARCHIVEQA_CAUSE_PRINTF_READ",
    "ARCHIVEQA_CAUSE_EXEC_REPEAT","ARCHIVEQA_CAUSE_EXEC_FAILURE","ARCHIVEQA_CAUSE_INSTALL_MFS_CREATE",
    "ARCHIVEQA_CAUSE_INSTALL_MFS_READBACK","ARCHIVEQA_CAUSE_INSTALL_MFS_FILE",
    "ARCHIVEQA_CAUSE_INSTALL_MFS_PRIVATE_SIZE","ARCHIVEQA_CAUSE_INSTALL_MFS_REFERENCE_SIZE",
    "ARCHIVEQA_CAUSE_INSTALL_MFS_CMP_REGULAR","ARCHIVEQA_CAUSE_INSTALL_MFS_CMP_STREAM",
    "ARCHIVEQA_CAUSE_INSTALL_MFS_CMP_REGULAR_ONLY","ARCHIVEQA_CAUSE_INSTALL_MFS_CMP_ERROR",
    "ARCHIVEQA_CAUSE_INSTALL_MFS_CMP_REGULAR_DIFFER",
    "ARCHIVEQA_CAUSE_INSTALL_MFS_CMP_FSTAT_PRIVATE","ARCHIVEQA_CAUSE_INSTALL_MFS_CMP_FSTAT_REFERENCE",
    "ARCHIVEQA_CAUSE_INSTALL_MFS_CMP_FDOPEN_PRIVATE","ARCHIVEQA_CAUSE_INSTALL_MFS_CMP_FDOPEN_REFERENCE",
    "ARCHIVEQA_CAUSE_INSTALL_MFS_CMP_REGULAR_ERROR","ARCHIVEQA_CAUSE_INSTALL_MFS_CMP_REGULAR_STATUS",
    "ARCHIVEQA_CAUSE_INSTALL_FILE_MMAP","ARCHIVEQA_CAUSE_INSTALL_MFS_CMP_EMPTY_LOG",
    "ARCHIVEQA_CAUSE_INSTALL_MFS_CMP_OPEN_PRIVATE","ARCHIVEQA_CAUSE_INSTALL_MFS_CMP_OPEN_REFERENCE",
    "ARCHIVEQA_CAUSE_INSTALL_MFS_CMP_READ_PRIVATE","ARCHIVEQA_CAUSE_INSTALL_MFS_CMP_READ_REFERENCE",
    "ARCHIVEQA_CAUSE_INSTALL_MFS_CMP_READ_REFERENCE_ADDRESS",
    "ARCHIVEQA_CAUSE_INSTALL_MFS_CMP_READ_REFERENCE_MEMORY",
    "ARCHIVEQA_CAUSE_INSTALL_MFS_CMP_READ_REFERENCE_IO",
    "ARCHIVEQA_CAUSE_INSTALL_MFS_CMP_READ_REFERENCE_BADFD",
    "ARCHIVEQA_CAUSE_INSTALL_MFS_CMP_READ_REFERENCE_ARGUMENT",
    "ARCHIVEQA_CAUSE_INSTALL_MFS_CMP_READ_REFERENCE_UNSUPPORTED",
    "ARCHIVEQA_CAUSE_INSTALL_MFS_CMP_DIFFER","ARCHIVEQA_CAUSE_INSTALL_MFS_CMP_BOOT",
    "ARCHIVEQA_CAUSE_INSTALL_MFS_CMP_SUPER","ARCHIVEQA_CAUSE_INSTALL_MFS_CMP_PAD",
    "ARCHIVEQA_CAUSE_INSTALL_MFS_CMP_BITMAP","ARCHIVEQA_CAUSE_INSTALL_MFS_CMP_INODE_ID",
    "ARCHIVEQA_CAUSE_INSTALL_MFS_CMP_INODE_SIZE","ARCHIVEQA_CAUSE_INSTALL_MFS_CMP_INODE_TIME",
    "ARCHIVEQA_CAUSE_INSTALL_MFS_CMP_INODE_ZONE","ARCHIVEQA_CAUSE_INSTALL_MFS_CMP_DIRECTORY",
    "ARCHIVEQA_CAUSE_INSTALL_MFS_CMP_PAYLOAD","ARCHIVEQA_CAUSE_INSTALL_MFS_CMP_TAIL",
    "ARCHIVEQA_CAUSE_INSTALL_MFS_FSCK","ARCHIVEQA_CAUSE_CLEANUP"};
static enum auth_event auth_prompt(struct auth_scan *s,unsigned char c)
{
    if (c=='\r' || c=='\n') {
        int good=0;
        enum auth_event event=AUTH_NONE;
        if (!s->overflow) {
            if (s->step==2 && s->used==4 && !memcmp(s->line,"1001",4)) {
                if (s->extended) {s->step=3;if(s->archive)event=AUTH_BASE_PHASE;}
                else good=1;
            } else if (s->step==3 && s->used==5 && !memcmp(s->line,"amd64",5)) {
                s->step=4;if(s->archive)event=AUTH_BASE_PHASE;
            } else if (s->step==4 && s->used==16 && !memcmp(s->line,"BIOS_RAM_FILE_OK",16)) {
                s->step=5;if(s->archive)event=AUTH_BASE_PHASE;
            } else if (s->step==5 && s->used==19 && !memcmp(s->line,"BIOS_RAM_CLEANUP_OK",19)) {
                if (s->archive) {s->step=7;event=AUTH_BASE_PHASE;}
                else good=1;
            } else if (s->step==8 && s->archive) {
                if (s->used==16 && !memcmp(s->line,"ARCHIVEQA_FAILED",16)) {
                    event=AUTH_ARCHIVE_FAILED;
                } else if (!s->archive_cause) {
                    for (size_t j=0;j<sizeof(archive_causes)/sizeof(*archive_causes);++j) {
                        if (s->used==strlen(archive_causes[j]) && !memcmp(s->line,archive_causes[j],s->used)) {
                            s->archive_cause=(unsigned)j+1;
                            event=AUTH_ARCHIVE_CAUSE;
                            break;
                        }
                    }
                }
                /* Report the independent mmap observation while still allowing
                 * the ordinary MFS fixture to report its own failure. */
                if (event==AUTH_NONE && s->archive==2 && s->archive_phase==2 && !s->mmap_failure) {
                    for (size_t j=0;j<sizeof(mmap_failures)/sizeof(*mmap_failures);++j) {
                        if (s->used==strlen(mmap_failures[j]) && !memcmp(s->line,mmap_failures[j],s->used)) {
                            s->mmap_failure=(unsigned)j+1;
                            event=AUTH_MMAP_FAILURE;
                            break;
                        }
                    }
                }
                if (event==AUTH_NONE && s->archive==2 && s->mmap_failure &&
                    !s->mfs_after_mmap_failure && !s->mmap_exit) {
                    if (!s->mmap_stage && !s->mmap_errno) {
                        for (size_t j=0;j<sizeof(mmap_stages)/sizeof(*mmap_stages);++j) {
                            if (s->used==strlen(mmap_stages[j]) &&
                                !memcmp(s->line,mmap_stages[j],s->used)) {
                                s->mmap_stage=(unsigned)j+1;
                                event=AUTH_MMAP_STAGE;
                                break;
                            }
                        }
                    }
                    if (event==AUTH_NONE && s->mmap_stage && !s->mmap_errno &&
                        (s->mmap_errno=mmap_number(s,"ARCHIVEQA_FILE_MMAP_ERRNO_",999)))
                        event=AUTH_MMAP_ERRNO;
                    if (event==AUTH_NONE &&
                        (s->mmap_exit=mmap_number(s,"ARCHIVEQA_FILE_MMAP_EXIT_",255)))
                        event=AUTH_MMAP_EXIT;
                }
                if (event==AUTH_NONE && s->archive==2 && s->mmap_failure &&
                    !s->mfs_after_mmap_failure && s->used==strlen("ARCHIVEQA_INSTALL_MFS_OK") &&
                    !memcmp(s->line,"ARCHIVEQA_INSTALL_MFS_OK",s->used)) {
                    s->mfs_after_mmap_failure=1;
                    event=AUTH_MFS_AFTER_MMAP_FAILURE;
                }
                /* A diagnostic is terminal for success even if a later marker appears. */
                if (event==AUTH_NONE && !s->archive_cause && !s->mmap_failure &&
                    s->archive_phase<fixture_phase_count(s->archive)) {
                    const char *phase=fixture_phase(s->archive,s->archive_phase);
                    int matched=s->used==strlen(phase) && !memcmp(s->line,phase,s->used);
                    /* Exact alternate observation, not an authorization or
                     * an entropy result; still require every later phase. */
                    if (!strcmp(phase,"ARCHIVEQA_RNG_NODE_PRESENT") &&
                        s->used==strlen("ARCHIVEQA_RNG_NODE_ABSENT") &&
                        !memcmp(s->line,"ARCHIVEQA_RNG_NODE_ABSENT",s->used)) {
                        matched=1;
                        s->rng_absent=1;
                    }
                    if (matched) {
                        if (++s->archive_phase==fixture_phase_count(s->archive)) good=1;
                        else event=AUTH_ARCHIVE_PHASE;
                    }
                }
            }
        }
        s->used=0;s->overflow=0;
        if(good){s->step=6;return AUTH_DONE;}
        return event;
    }
    if(s->step==6 || s->overflow) return AUTH_NONE;
    if(s->used==sizeof(s->line)){s->overflow=1;return AUTH_NONE;}
    s->line[s->used++]=(char)c;
    if(s->step==0 && s->used==9 && !memcmp(s->line,"Password:",9)) {
        s->step=1;s->used=0;return AUTH_PASSWORD;
    }
    if(s->step==1 && s->used==2 && !memcmp(s->line,"$ ",2)) {
        s->step=2;s->used=0;return AUTH_ID;
    }
    if(s->archive && s->used==2 && !memcmp(s->line,"$ ",2)) {
        if (s->step==7) {s->step=8;s->used=0;return AUTH_ARCHIVE_START;}
        if (s->step==8) {s->used=0;return AUTH_ARCHIVE_FAILED;}
    }
    return AUTH_NONE;
}
static int read_fixture_password(const char *path,char password[33])
{
    int fd=open(path,O_RDONLY|O_NOFOLLOW);
    if(fd<0) return 0;
    struct stat st;size_t used=0;int ok=0;
    if(fstat(fd,&st) || !S_ISREG(st.st_mode) || st.st_uid!=geteuid() ||
        (st.st_mode&0777)!=0600 || st.st_size!=32) goto done;
    while(used<32) {
        ssize_t n=read(fd,password+used,32-used);
        if(n<0 && errno==EINTR) continue;
        if(n<=0) goto done;
        used+=(size_t)n;
    }
    for(size_t i=0;i<32;++i)
        if(!((password[i]>='0'&&password[i]<='9') ||
            (password[i]>='a'&&password[i]<='f'))) goto done;
    password[32]='\r';ok=1;
done:
    close(fd);return ok;
}
static void clear_fixture_password(char password[33])
{
    volatile char *p=password;
    for(size_t i=0;i<33;++i) p[i]=0;
}
static int write_all(int fd,const char *p,size_t n)
{
    while (n) {
        ssize_t k=write(fd,p,n);
        if(k<0 && errno==EINTR) continue;
        if(k<=0) return -1;
        p+=k;
        n-=(size_t)k;
    }
    return 0;
}

static int publish_auth_result(const char *path,int extended,int archive)
{
    static const char marker[]="HOST: BOOTQA UID 1001 VERIFIED\n";
    static const char extra[]="HOST: BOOTQA AMD64 AND RAM FILE VERIFIED\n";
    static const char archives[]="HOST: BOOTQA NATIVE ARCHIVE FIXTURE VERIFIED\n";
    static const char installer[]="HOST: BOOTQA NATIVE INSTALLER MFS FIXTURE VERIFIED\n";
    int fd=open(path,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW,0600);
    if(fd<0) return 0;
    int result=write_all(fd,marker,sizeof(marker)-1);
    if (!result && extended) result=write_all(fd,extra,sizeof(extra)-1);
    if (!result && archive==1) result=write_all(fd,archives,sizeof(archives)-1);
    if (!result && archive==2) result=write_all(fd,installer,sizeof(installer)-1);
    int closed=close(fd);
    return result==0 && closed==0;
}
static int selftest(void)
{
    const char *tests[]={"login:","minix login:","error: login:",
        "diagnostic mentions login:","x login:\nlogin:","bad! login:"};
    const int expected[]={1,1,0,0,1,0};
    for(size_t i=0;i<sizeof(tests)/sizeof(tests[0]);++i) {
        struct prompt_scan s={0};
        unsigned n=0;
        for(const unsigned char *p=(const unsigned char *)tests[i];*p;++p)
            if(login_prompt(&s,*p)) {++n;s.sent=1;}
        if(n!=(unsigned)expected[i]) return 1;
    }
    struct auth_scan auth={0};
    const char *stream="diagnostic Password:\nPassword:\r\nPassword:\r\n# \r\n$ \r\nid -u\r\n1001\r\n$ ";
    unsigned seen[4]={0};
    for(const unsigned char *p=(const unsigned char *)stream;*p;++p)
        ++seen[auth_prompt(&auth,*p)];
    if(seen[AUTH_PASSWORD]!=1 || seen[AUTH_ID]!=1 || seen[AUTH_DONE]!=1) return 1;
    struct auth_scan bios={.extended=1};
    const char *bios_stream="Password:\r\n$ \r\n1001\r\ni386\r\nBIOS_RAM_FILE_OK\r\namd64\r\nBIOS_RAM_CLEANUP_OK\r\nBIOS_RAM_FILE_OK\r\nBIOS_RAM_CLEANUP_OK\r\n";
    memset(seen,0,sizeof(seen));
    for(const unsigned char *p=(const unsigned char *)bios_stream;*p;++p)
        ++seen[auth_prompt(&bios,*p)];
    if(seen[AUTH_PASSWORD]!=1 || seen[AUTH_ID]!=1 || seen[AUTH_DONE]!=1 || bios.step!=6) return 1;
    struct auth_scan arch={.extended=1,.archive=1};
    const char *before="Password:\r\n$ \r\n1001\r\nARCHIVEQA_OK\r\namd64\r\nBIOS_RAM_FILE_OK\r\nBIOS_RAM_CLEANUP_OK\r\necho ARCHIVEQA_OK\r\n";
    for (const unsigned char *p=(const unsigned char *)before;*p;++p)
        if (auth_prompt(&arch,*p)==AUTH_DONE) return 1;
    if (arch.step!=7) return 1;
    if (auth_prompt(&arch,'$')!=AUTH_NONE || auth_prompt(&arch,' ')!=AUTH_ARCHIVE_START) return 1;
    unsigned done=0, phases=0;
    const char *receipts="echo ARCHIVEQA_OK\r\nARCHIVEQA_START\r\nARCHIVEQA_HOME_OK\r\nARCHIVEQA_PAYLOAD_OK\r\nARCHIVEQA_TAR_OK\r\nARCHIVEQA_GZIP_OK\r\nARCHIVEQA_RNG_NODE_ABSENT\r\nARCHIVEQA_DECODE_START\r\nARCHIVEQA_DECODE_SIZE_OK\r\nARCHIVEQA_LIST_START\r\nARCHIVEQA_LIST_OK\r\nARCHIVEQA_RESTORE_START\r\nARCHIVEQA_PLAIN_OK\r\nARCHIVEQA_PAX_Z_OK\r\nARCHIVEQA_COMPARE_OK\r\nARCHIVEQA_PRINTF_OK\r\nARCHIVEQA_EXEC_OK\r\nARCHIVEQA_OK\r\n";
    for(const unsigned char *p=(const unsigned char *)receipts;*p;++p) {
        enum auth_event event=auth_prompt(&arch,*p);
        if(event==AUTH_DONE) ++done;
        if(event==AUTH_ARCHIVE_PHASE) ++phases;
    }
    if(done!=1 || phases!=16 || arch.step!=6 || !arch.rng_absent) return 1;
    /* A prior archive-only success does not prove the exec lifecycle. */
    struct auth_scan missing={.extended=1,.archive=1,.step=8,.archive_phase=15};
    for(const unsigned char *p=(const unsigned char *)"ARCHIVEQA_OK\r\nARCHIVEQA_EXEC_OK extra\r\n";*p;++p)
        if(auth_prompt(&missing,*p)!=AUTH_NONE) return 1;
    if(missing.archive_phase!=15 || missing.step!=8) return 1;
    /* Each separate boot proves its own fixture. An unrelated archive
     * receipt or non-exact installer receipt cannot complete the second. */
    struct auth_scan install={.extended=1,.archive=2,.step=8};
    for(const unsigned char *p=(const unsigned char *)"ARCHIVEQA_START\r\nARCHIVEQA_HOME_OK\r\nARCHIVEQA_EXEC_OK\r\nARCHIVEQA_OK\r\nARCHIVEQA_INSTALL_MFS_OK extra\r\n";*p;++p)
        if(auth_prompt(&install,*p)==AUTH_DONE) return 1;
    if(install.archive_phase!=2 || install.step!=8) return 1;
    for(const unsigned char *p=(const unsigned char *)"ARCHIVEQA_FILE_MMAP_OK\r\nARCHIVEQA_INSTALL_MFS_OK\r\nARCHIVEQA_OK\r\n";*p;++p)
        if(auth_prompt(&install,*p)==AUTH_DONE) break;
    if(install.step!=6) return 1;
    struct auth_scan refused={.extended=1,.archive=2,.step=8,.archive_phase=2};
    for(const unsigned char *p=(const unsigned char *)"ARCHIVEQA_CAUSE_INSTALL_MFS_FSCK\r\nARCHIVEQA_INSTALL_MFS_OK\r\nARCHIVEQA_OK\r\n";*p;++p)
        if(auth_prompt(&refused,*p)==AUTH_DONE) return 1;
    if(!refused.archive_cause || refused.step!=8) return 1;
    struct auth_scan mmap_failed={.extended=1,.archive=2,.step=8,.archive_phase=2};
    unsigned mmap_events=0;
    const char *mmap_refusal="ARCHIVEQA_FILE_MMAP_FAILED_SHARED extra\r\nARCHIVEQA_FILE_MMAP_FAILED_SHARED\r\nARCHIVEQA_FILE_MMAP_STAGE_SHARED_READ\r\nARCHIVEQA_FILE_MMAP_EXIT_139\r\nARCHIVEQA_FILE_MMAP_OK\r\nARCHIVEQA_INSTALL_MFS_OK\r\nARCHIVEQA_OK\r\nARCHIVEQA_CAUSE_INSTALL_MFS_CMP_READ_PRIVATE\r\n";
    for (const unsigned char *p=(const unsigned char *)mmap_refusal;*p;++p) {
        enum auth_event e=auth_prompt(&mmap_failed,*p);
        if(e==AUTH_DONE) return 1;
        if(e==AUTH_MMAP_FAILURE) ++mmap_events;
    }
    if(mmap_events!=1 || !mmap_failed.mmap_failure || !mmap_failed.mmap_stage ||
        strcmp(mmap_stages[mmap_failed.mmap_stage-1],"ARCHIVEQA_FILE_MMAP_STAGE_SHARED_READ") ||
        mmap_failed.mmap_errno || mmap_failed.mmap_exit!=139 ||
        !mmap_failed.mfs_after_mmap_failure || !mmap_failed.archive_cause ||
        mmap_failed.archive_phase!=2) return 1;
    struct auth_scan failed={.extended=1,.archive=1,.step=8};
    unsigned errors=0;
    for(const unsigned char *p=(const unsigned char *)"ARCHIVEQA_FAILED\r\n";*p;++p)
        if(auth_prompt(&failed,*p)==AUTH_ARCHIVE_FAILED) ++errors;
    if(errors!=1) return 1;
    struct auth_scan diagnosed={.extended=1,.archive=1,.step=8,.archive_phase=3};
    unsigned causes=0;
    const char *diagnostics="ARCHIVEQA_CAUSE_arbitrary\r\nARCHIVEQA_CAUSE_PAX_CWD extra\r\nARCHIVEQA_CAUSE_PAX_CWD\r\nARCHIVEQA_CAUSE_PAX_OPEN\r\nARCHIVEQA_TAR_OK\r\nARCHIVEQA_OK\r\nARCHIVEQA_FAILED\r\n";
    for (const unsigned char *p=(const unsigned char *)diagnostics;*p;++p) {
        enum auth_event event=auth_prompt(&diagnosed,*p);
        if(event==AUTH_ARCHIVE_CAUSE) ++causes;
        if(event==AUTH_DONE) return 1;
    }
    if(causes!=1 || !diagnosed.archive_cause || diagnosed.archive_phase!=3) return 1;
    static const char *const probe_causes[]={
        "ARCHIVEQA_CAUSE_RESTORE_EMPTY_DIAG_CLEANUP",
        "ARCHIVEQA_CAUSE_RESTORE_PROBE_CHILD_ERROR",
        "ARCHIVEQA_CAUSE_RESTORE_PROBE_CHILD_EXEC",
        "ARCHIVEQA_CAUSE_RESTORE_PROBE_CHILD_SIGNAL",
        "ARCHIVEQA_CAUSE_RESTORE_PROBE_CHILD_OTHER",
        "ARCHIVEQA_CAUSE_RESTORE_EMPTY_E0_P0_L0_C0",
        "ARCHIVEQA_CAUSE_RESTORE_EMPTY_E0_P0_L0_C1",
        "ARCHIVEQA_CAUSE_RESTORE_EMPTY_E0_P0_L1_C0",
        "ARCHIVEQA_CAUSE_RESTORE_EMPTY_E0_P0_L1_C1",
        "ARCHIVEQA_CAUSE_RESTORE_EMPTY_E0_P1_L0_C0",
        "ARCHIVEQA_CAUSE_RESTORE_EMPTY_E0_P1_L0_C1",
        "ARCHIVEQA_CAUSE_RESTORE_EMPTY_E0_P1_L1_C0",
        "ARCHIVEQA_CAUSE_RESTORE_EMPTY_E0_P1_L1_C1",
        "ARCHIVEQA_CAUSE_RESTORE_EMPTY_E1_P0_L0_C0",
        "ARCHIVEQA_CAUSE_RESTORE_EMPTY_E1_P0_L0_C1",
        "ARCHIVEQA_CAUSE_RESTORE_EMPTY_E1_P0_L1_C0",
        "ARCHIVEQA_CAUSE_RESTORE_EMPTY_E1_P0_L1_C1",
        "ARCHIVEQA_CAUSE_RESTORE_EMPTY_E1_P1_L0_C0",
        "ARCHIVEQA_CAUSE_RESTORE_EMPTY_E1_P1_L0_C1",
        "ARCHIVEQA_CAUSE_RESTORE_EMPTY_E1_P1_L1_C0",
        "ARCHIVEQA_CAUSE_RESTORE_EMPTY_E1_P1_L1_C1",
        "ARCHIVEQA_CAUSE_RESTORE_PROBE_CWD",
        "ARCHIVEQA_CAUSE_RESTORE_PROBE_DIR",
        "ARCHIVEQA_CAUSE_RESTORE_PROBE_NOCLOBBER_OPEN",
        "ARCHIVEQA_CAUSE_RESTORE_PROBE_OPEN_CLEANUP",
        "ARCHIVEQA_CAUSE_RESTORE_PROBE_CREATE_ABSENT",
        "ARCHIVEQA_CAUSE_RESTORE_PROBE_COUNT",
        "ARCHIVEQA_CAUSE_RESTORE_PROBE_EMPTY",
        "ARCHIVEQA_CAUSE_RESTORE_PROBE_PARTIAL",
        "ARCHIVEQA_CAUSE_RESTORE_PROBE_STATUS_BYTES",
        "ARCHIVEQA_CAUSE_RESTORE_PROBE_STATUS_CONTENT",
    };
    for(size_t j=0;j<sizeof(probe_causes)/sizeof(*probe_causes);++j) {
        struct auth_scan probe={.extended=1,.archive=1,.step=8,.archive_phase=11};
        for(const unsigned char *p=(const unsigned char *)probe_causes[j];*p;++p)
            if(auth_prompt(&probe,*p)!=AUTH_NONE) return 1;
        if(auth_prompt(&probe,'!')!=AUTH_NONE || auth_prompt(&probe,'\n')!=AUTH_NONE) return 1;
        for(const unsigned char *p=(const unsigned char *)probe_causes[j];*p;++p)
            if(auth_prompt(&probe,*p)!=AUTH_NONE) return 1;
        if(auth_prompt(&probe,'\n')!=AUTH_ARCHIVE_CAUSE || !probe.archive_cause ||
            strcmp(archive_causes[probe.archive_cause-1],probe_causes[j])) return 1;
        for(const unsigned char *p=(const unsigned char *)"ARCHIVEQA_PLAIN_OK\r\nARCHIVEQA_OK\r\n";*p;++p)
            if(auth_prompt(&probe,*p)==AUTH_DONE) return 1;
        if(probe.archive_phase!=11) return 1;
    }
    puts("PASS: archive fixture requires exact marker after native identity and RAM checks");
    puts("PASS: fixed guest login prompt scanner, at most one username");
    puts("PASS: bootqa prompt and exact identity result, one password and one command");
    puts("PASS: BIOS pipe mode also requires native machine and RAM file readback/cleanup results in order");
    return 0;
}

int main(int argc,char **argv)
{
    if(argc==2 && !strcmp(argv[1],"--selftest")) return selftest();
    if(argc!=3 && argc!=5) return 2;
    const int auth=argc==5;
    const int archive=!strcmp(argv[1],"--installer-stdio") ? 2 : !strcmp(argv[1],"--archive-stdio");
    const int stdio=archive||!strcmp(argv[1],"--stdio");
    if(stdio&&!auth) return 2;
    char password[33]={0};
    if(auth && !read_fixture_password(argv[3],password)) {clear_fixture_password(password);return 2;}
    struct sockaddr_un a={.sun_family=AF_UNIX};
    if(strlen(argv[1])>=sizeof(a.sun_path)) {clear_fixture_password(password);return 2;}
    strcpy(a.sun_path,argv[1]);
    signal(SIGPIPE,SIG_IGN);
    FILE *log=fopen(argv[2],"ab");
    if(!log) {clear_fixture_password(password);return 1;}
    int fd=-1,send_fd=-1;
    const struct timespec delay={0,100000000};
    if(stdio) { fd=STDIN_FILENO; send_fd=STDOUT_FILENO; }
    else {
        for(unsigned attempt=0;attempt<100;++attempt) {
            fd=socket(AF_UNIX,SOCK_STREAM,0);
            if(fd<0) break;
            if(connect(fd,(struct sockaddr *)&a,sizeof(a))==0) break;
            close(fd);
            fd=-1;
            nanosleep(&delay,NULL);
        }
        send_fd=fd;
    }
    if(fd<0){clear_fixture_password(password);fclose(log);return 1;}
    struct prompt_scan scan={0};
    struct auth_scan auth_state={.extended=stdio,.archive=archive};
    /* This mode is only for a newly booted disposable RAM image, using
     * the unprivileged generated account. Exclusive creation protects
     * an existing path; cleanup touches only our successfully created
     * file. The 1560-byte check requires space for three 520-byte utmpx
     * records (verified by the separate target ABI test). No real disk,
     * privileged command or persistent claim. */
    static const char bios_commands[]="id -u; uname -m; f=\"$HOME/.bios-qa-$$\"; "
        "(umask 077; set -C; echo BIOS_RAM_FILE_OK > \"$f\") && cat \"$f\" && rm \"$f\" && "
        "test ! -e \"$f\" && test \"$(wc -c < /var/run/utmpx)\" -ge 1560 && echo BIOS_RAM_CLEANUP_OK\r";
    struct pollfd p={.fd=fd,.events=POLLIN};
    time_t start=time(NULL);
    char buf[4096];
    int ok=0;
    while(time(NULL)-start<310) {
        int r=poll(&p,1,1000);
        if(r<0 && errno==EINTR) continue;
        if(r<0) break;
        if(!r) continue;
        ssize_t n=read(fd,buf,sizeof(buf));
        if(n<0 && errno==EINTR) continue;
        if(n<=0) {ok=auth ? auth_state.step==6 : scan.sent;break;}
        if((!auth || auth_state.step==0) &&
            (fwrite(buf,1,(size_t)n,log)!=(size_t)n || fflush(log))) break;
        for(ssize_t i=0;i<n;++i) {
            if(!scan.sent) {
                if(!login_prompt(&scan,(unsigned char)buf[i])) continue;
                if(write_all(send_fd,auth?"bootqa\r":"root\r",auth?7:5)<0) goto done;
                scan.sent=1;continue;
            }
            if(!auth) continue;
            enum auth_event event=auth_prompt(&auth_state,(unsigned char)buf[i]);
            if(event==AUTH_PASSWORD) {
                if(write_all(send_fd,password,sizeof(password))<0) goto done;
                clear_fixture_password(password);
                if(fputs("\nHOST: BOOTQA PASSWORD SENT\n",log)<0 || fflush(log)) goto done;
            } else if(event==AUTH_ID) {
                if(archive && (fputs("HOST: BOOTQA SHELL PROMPT VERIFIED\n",log)<0 || fflush(log))) goto done;
                if(write_all(send_fd,stdio?bios_commands:"id -u\r",stdio?sizeof(bios_commands)-1:6)<0) goto done;
            } else if(event==AUTH_BASE_PHASE) {
                const char *phase=auth_state.step==3?"UID VERIFIED":auth_state.step==4?"AMD64 VERIFIED":auth_state.step==5?"RAM FILE VERIFIED":"RAM CLEANUP VERIFIED";
                if(fprintf(log,"HOST: BOOTQA %s\n",phase)<0 || fflush(log)) goto done;
            } else if(event==AUTH_ARCHIVE_START) {
                static const char command[]="sh /archiveqa/run.sh\r";
                if(fputs("HOST: BOOTQA RAM CHECKS COMPLETE; STARTING ARCHIVE FIXTURE\n",log)<0 || fflush(log) ||
                    write_all(send_fd,command,sizeof(command)-1)<0) goto done;
            } else if(event==AUTH_ARCHIVE_PHASE) {
                const char *phase=fixture_phase(archive,auth_state.archive_phase-1);
                if(auth_state.rng_absent && !strcmp(phase,"ARCHIVEQA_RNG_NODE_PRESENT"))
                    phase="ARCHIVEQA_RNG_NODE_ABSENT";
                if(fprintf(log,"HOST: %s\n",phase)<0 || fflush(log)) goto done;
            } else if(event==AUTH_MMAP_FAILURE) {
                if(fprintf(log,"HOST: %s\n",mmap_failures[auth_state.mmap_failure-1])<0 || fflush(log)) goto done;
            } else if(event==AUTH_MMAP_STAGE) {
                if(fprintf(log,"HOST: %s\n",mmap_stages[auth_state.mmap_stage-1])<0 || fflush(log)) goto done;
            } else if(event==AUTH_MMAP_ERRNO) {
                if(fprintf(log,"HOST: ARCHIVEQA_FILE_MMAP_ERRNO_%u\n",auth_state.mmap_errno)<0 || fflush(log)) goto done;
            } else if(event==AUTH_MMAP_EXIT) {
                if(fprintf(log,"HOST: ARCHIVEQA_FILE_MMAP_EXIT_%u\n",auth_state.mmap_exit)<0 || fflush(log)) goto done;
            } else if(event==AUTH_MFS_AFTER_MMAP_FAILURE) {
                if(fputs("HOST: ARCHIVEQA_INSTALL_MFS_OK (mmap failed; installer not qualified)\n",log)<0 || fflush(log)) goto done;
            } else if(event==AUTH_ARCHIVE_CAUSE) {
                if(fprintf(log,"HOST: %s\n",archive_causes[auth_state.archive_cause-1])<0 || fflush(log)) goto done;
            } else if(event==AUTH_ARCHIVE_FAILED) {
                if(fputs("HOST: ARCHIVE FIXTURE FAILED BEFORE COMPLETION\n",log)<0 || fflush(log)) goto done;
                goto done;
            } else if(event==AUTH_DONE) {
                if(!publish_auth_result(argv[4],stdio,archive)) goto done;
                if(fputs("HOST: BOOTQA UID 1001 VERIFIED\n",log)<0 || fflush(log)) goto done;
                if(stdio && (fputs("HOST: BOOTQA AMD64 AND RAM FILE VERIFIED\n",log)<0 || fflush(log))) goto done;
                if(archive==1 && (fputs("HOST: BOOTQA NATIVE ARCHIVE FIXTURE VERIFIED\n",log)<0 || fflush(log))) goto done;
                if(archive==2 && (fputs("HOST: BOOTQA NATIVE INSTALLER MFS FIXTURE VERIFIED\n",log)<0 || fflush(log))) goto done;
                ok=1;
                if(stdio) goto done;
            }
        }
    }
done:
    clear_fixture_password(password);
    close(fd);
    if(send_fd!=fd) close(send_fd);
    if(fclose(log)) return 1;
    return ok?0:1;
}
