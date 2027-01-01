/*
 * Changes:
 *   Nov 22, 2009:	added basic live update support  (Cristiano Giuffrida)
 *   Mar 02, 2009:	Extended isolation policies  (Jorrit N. Herder)
 *   Jul 22, 2005:	Created  (Jorrit N. Herder)
 */

#include <paths.h>
#include <stdint.h>

#include <sys/exec_elf.h>

#include "inc.h"
#include "detach_label.h"

#include "kernel/proc.h"

static int run_script(struct rproc *rp);

/* Existing nonblocking srv_fork requires a real PM/VFS round trip before
 * the service can be mapped. libc setuid uses -1/positive errno. */
static int
sync_vfs_fork(void)
{
  if (setuid(0) == 0) return OK;
  return errno > 0 ? -errno : EIO;
}

/* IPC transport success is not a successful device operation. */
static int
device_manager_request(struct rprocpub *rpub, int type)
{
  message m;
  endpoint_t ep;
  int r;

  if ((r = ds_retrieve_label_endpt("devman", &ep)) != OK)
      return r;

  memset(&m, 0, sizeof(m));
  m.m_type = type;
  m.DEVMAN_ENDPOINT = rpub->endpoint;
  m.DEVMAN_DEVICE_ID = rpub->devman_id;
  if ((r = ipc_sendrec(ep, &m)) != OK)
      return r;
  if (m.m_type != DEVMAN_REPLY)
      return EPROTO;
#if LONG_MAX > INT_MAX
  if (m.DEVMAN_RESULT < INT_MIN || m.DEVMAN_RESULT > INT_MAX)
      return EPROTO;
#endif
  /* The internal error convention is negative, even if a legacy device
   * provider returned positive errno. Never narrow a native long first. */
  r = (int)m.DEVMAN_RESULT;
  return r > 0 ? -r : r;
}


/*===========================================================================*
 *				caller_is_root				     *
 *===========================================================================*/
static int caller_is_root(endpoint)
endpoint_t endpoint;				/* caller endpoint */
{
  uid_t euid;

  /* Check if caller has root user ID. */
  euid = getnuid(endpoint);
  if (rs_verbose && euid != 0)
  {
	printf("RS: got unauthorized request from endpoint %d\n", endpoint);
  }
  
  return euid == 0;
}

/*===========================================================================*
 *				caller_can_control			     *
 *===========================================================================*/
static int caller_can_control(endpoint, target_rp)
endpoint_t endpoint;
struct rproc *target_rp;
{
  int control_allowed = 0;
  register struct rproc *rp;
  register struct rprocpub *rpub;
  char *proc_name;
  int c;

  proc_name = target_rp->r_pub->proc_name;

  /* Check if label is listed in caller's isolation policy. */
  for (rp = BEG_RPROC_ADDR; rp < END_RPROC_ADDR; rp++) {
	if (!(rp->r_flags & RS_IN_USE))
		continue;

	rpub = rp->r_pub;
	if (rpub->endpoint == endpoint) {
		break;
	}
  }
  if (rp == END_RPROC_ADDR) return 0;

  for (c = 0; c < rp->r_nr_control; c++) {
	if (strcmp(rp->r_control[c], proc_name) == 0) {
		control_allowed = 1;
		break;
	}
  }

  if (rs_verbose) 
	printf("RS: allowing %u control over %s via policy: %s\n",
		endpoint, target_rp->r_pub->label,
		control_allowed ? "yes" : "no");

  return control_allowed;
}

/*===========================================================================*
 *			     check_call_permission			     *
 *===========================================================================*/
int check_call_permission(caller, call, rp)
endpoint_t caller;
int call;
struct rproc *rp;
{
/* Check if the caller has permission to execute a particular call. */
  struct rprocpub *rpub;
  int call_allowed;

  /* Caller should be either root or have control privileges. */
  call_allowed = caller_is_root(caller);
  if(rp) {
      call_allowed |= caller_can_control(caller, rp);
  }
  if(!call_allowed) {
      return EPERM;
  }

  if(rp) {
      rpub = rp->r_pub;

      /* Only allow RS_EDIT if the target is a user process. */
      if(!(rp->r_priv.s_flags & SYS_PROC)) {
          if(call != RS_EDIT) return EPERM;
      }

      /* Disallow the call if an update is in progress. */
      if(RUPDATE_IS_UPDATING()) {
      	  return EBUSY;
      }

      /* Disallow the call if another call is in progress for the service. */
      if((rp->r_flags & RS_LATEREPLY)
          || (rp->r_flags & RS_INITIALIZING)) {
          return EBUSY;
      }

      /* Only allow RS_DOWN and RS_RESTART if the service has terminated. */
      if(rp->r_flags & RS_TERMINATED) {
          if(call != RS_DOWN && call != RS_RESTART) return EPERM;
      }

      /* Disallow RS_DOWN for core system services. */
      if (rpub->sys_flags & SF_CORE_SRV) {
          if(call == RS_DOWN) return EPERM;
      }
  }

  return OK;
}

/*===========================================================================*
 *				copy_rs_start				     *
 *===========================================================================*/
int copy_rs_start(src_e, src_rs_start, dst_rs_start)
endpoint_t src_e;
char *src_rs_start;
struct rs_start *dst_rs_start;
{
  int r;

  r = sys_datacopy(src_e, (vir_bytes) src_rs_start, 
  	SELF, (vir_bytes) dst_rs_start, sizeof(struct rs_start));

  return r;
}

/*===========================================================================*
 *				copy_label				     *
 *===========================================================================*/
int copy_label(src_e, src_label, src_len, dst_label, dst_len)
endpoint_t src_e;
char *src_label;
size_t src_len;
char *dst_label;
size_t dst_len;
{
  int s, len;

  len = MIN(dst_len-1, src_len);

  s = sys_datacopy(src_e, (vir_bytes) src_label,
	SELF, (vir_bytes) dst_label, len);
  if (s != OK) return s;

  dst_label[len] = 0;

  return OK;
}

/*===========================================================================*
 *			      init_state_data				     *
 *===========================================================================*/
int init_state_data(endpoint_t src_e, int prepare_state,
    struct rs_state_data *src_rs_state_data,
    struct rs_state_data *dst_rs_state_data)
{
  int s, i, j, num_ipc_filters = 0;
  struct rs_ipc_filter_el (*rs_ipc_filter_els)[IPCF_MAX_ELEMENTS];
  struct rs_ipc_filter_el rs_ipc_filter[IPCF_MAX_ELEMENTS];
  size_t rs_ipc_filter_size = sizeof(rs_ipc_filter);
  ipc_filter_el_t (*ipcf_els_buff)[IPCF_MAX_ELEMENTS] = NULL;
  size_t ipcf_els_buff_size = 0;
  void *eval = NULL;
  size_t eval_len = 0, state_size = 0;

  dst_rs_state_data->size = 0;
  dst_rs_state_data->eval_addr = NULL;
  dst_rs_state_data->eval_len = 0;
  dst_rs_state_data->ipcf_els = NULL;
  dst_rs_state_data->ipcf_els_size  = 0;
  if(src_rs_state_data->size != sizeof(struct rs_state_data)) {
      return E2BIG;
  }

  /* Initialize eval expression. */
  if(prepare_state == SEF_LU_STATE_EVAL) {
      if(src_rs_state_data->eval_len == 0 || !src_rs_state_data->eval_addr) {
          return EINVAL;
      }
      if (src_rs_state_data->eval_len == SIZE_MAX)
          return E2BIG;
      eval_len = src_rs_state_data->eval_len;
      eval = malloc(eval_len+1);
      if(!eval) {
          return ENOMEM;
      }
      s = sys_datacopy(src_e, (vir_bytes) src_rs_state_data->eval_addr,
          SELF, (vir_bytes) eval, eval_len);
      if(s != OK) {
          goto failed;
      }
      *((char*)eval + eval_len) = '\0';
      state_size = src_rs_state_data->size;
  }

  /* Initialize ipc filters. */
  if(src_rs_state_data->ipcf_els_size % rs_ipc_filter_size) {
      s = E2BIG;
      goto failed;
  }
  rs_ipc_filter_els = src_rs_state_data->ipcf_els;
  num_ipc_filters = src_rs_state_data->ipcf_els_size / rs_ipc_filter_size;
  if(!rs_ipc_filter_els) {
      goto prepared;
  }

  ipcf_els_buff_size = sizeof(ipc_filter_el_t)*IPCF_MAX_ELEMENTS*num_ipc_filters;
  if(src_e == VM_PROC_NR) {
      ipcf_els_buff_size += sizeof(ipc_filter_el_t)*IPCF_MAX_ELEMENTS;
  }
  ipcf_els_buff = malloc(ipcf_els_buff_size);
  if(!ipcf_els_buff) {
      s = ENOMEM;
      goto failed;
  }
  memset(ipcf_els_buff, 0, ipcf_els_buff_size);
  for(i=0;i<num_ipc_filters;i++) {
      s = sys_datacopy(src_e, (vir_bytes) rs_ipc_filter_els[i],
          SELF, (vir_bytes) rs_ipc_filter, rs_ipc_filter_size);
      if(s != OK) {
          goto failed;
      }
      for(j=0;j<IPCF_MAX_ELEMENTS && rs_ipc_filter[j].flags;j++) {
          endpoint_t m_source = 0;
          int m_type = 0;
          int flags = rs_ipc_filter[j].flags;
          if(flags & IPCF_MATCH_M_TYPE) {
              m_type = rs_ipc_filter[j].m_type;
          }
          if(flags & IPCF_MATCH_M_SOURCE) {
              if(ds_retrieve_label_endpt(rs_ipc_filter[j].m_label,&m_source) != OK) {
                  /* try to see if an endpoint was provided as label */
                  char *buff;
                  if(!strcmp("ANY_USR", rs_ipc_filter[j].m_label)) {
                      m_source = ANY_USR;
                  }
                  else if(!strcmp("ANY_SYS", rs_ipc_filter[j].m_label)) {
                      m_source = ANY_SYS;
                  }
                  else if(!strcmp("ANY_TSK", rs_ipc_filter[j].m_label)) {
                      m_source = ANY_TSK;
                  }
                  else {
                      errno=0;
                      m_source = strtol(rs_ipc_filter[j].m_label, &buff, 10);
                      if(errno || strcmp(buff, "")) {
                            s = ESRCH;
                            goto failed;
                      }
                  }
              }
          }
          ipcf_els_buff[i][j].flags = flags;
          ipcf_els_buff[i][j].m_source = m_source;
          ipcf_els_buff[i][j].m_type = m_type;
      }
  }
  if(src_e == VM_PROC_NR) {
      /* Make sure VM can still talk to us at update time. */
      ipcf_els_buff[i][0].flags = (IPCF_EL_WHITELIST|IPCF_MATCH_M_SOURCE|IPCF_MATCH_M_TYPE);
      ipcf_els_buff[i][0].m_source = RS_PROC_NR;
      ipcf_els_buff[i][0].m_type = VM_RS_UPDATE;
  }
  state_size = src_rs_state_data->size;

prepared:
  /* Publish both allocations only after preparation succeeds. The existing
   * update-descriptor cleanup owns them from this point onwards. */
  dst_rs_state_data->size = state_size;
  dst_rs_state_data->eval_addr = eval;
  dst_rs_state_data->eval_len = eval_len;
  dst_rs_state_data->ipcf_els = ipcf_els_buff;
  dst_rs_state_data->ipcf_els_size = ipcf_els_buff_size;
  return OK;

failed:
  free(ipcf_els_buff);
  free(eval);
  return s;
}

/*===========================================================================*
 *			        build_cmd_dep				     *
 *===========================================================================*/
void build_cmd_dep(struct rproc *rp)
{
  struct rprocpub *rpub;
  int arg_count;
  int len;
  char *cmd_ptr;

  rpub = rp->r_pub;

  /* Build argument vector to be passed to execute call. The format of the
   * arguments vector is: path, arguments, NULL. 
   */
  strcpy(rp->r_args, rp->r_cmd);		/* copy raw command */
  arg_count = 0;				/* initialize arg count */
  rp->r_argv[arg_count++] = rp->r_args;		/* start with path */
  cmd_ptr = rp->r_args;				/* do some parsing */ 
  while(*cmd_ptr != '\0') {			/* stop at end of string */
      if (*cmd_ptr == ' ') {			/* next argument */
          *cmd_ptr = '\0';			/* terminate previous */
	  while (*++cmd_ptr == ' ') ; 		/* skip spaces */
	  if (*cmd_ptr == '\0') break;		/* no arg following */
	  /* There are ARGV_ELEMENTS elements; must leave one for null */
	  if (arg_count>=ARGV_ELEMENTS-1) {	/* arg vector full */
		printf("RS: build_cmd_dep: too many args\n");
	  	break;
	  }
	  assert(arg_count < ARGV_ELEMENTS);
          rp->r_argv[arg_count++] = cmd_ptr;	/* add to arg vector */
      }
      cmd_ptr ++;				/* continue parsing */
  }
  assert(arg_count < ARGV_ELEMENTS);
  rp->r_argv[arg_count] = NULL;			/* end with NULL pointer */
  rp->r_argc = arg_count;
}

/*===========================================================================*
 *				end_srv_init				     *
 *===========================================================================*/
void end_srv_init(struct rproc *rp)
{
  struct rprocpub *rpub;
  int r;

  rpub = rp->r_pub;

  /* See if a late reply has to be sent. */
  late_reply(rp, OK);

  /* If the service has completed initialization after a crash
   * make the new instance active and cleanup the old replica.
   * If the service was part of a scheduled update, schedule the new
   * replica for the same update.
   */
  if(rp->r_prev_rp) {
      if(SRV_IS_UPD_SCHEDULED(rp->r_prev_rp)) {
          rupdate_upd_move(rp->r_prev_rp, rp);
      }
      cleanup_service(rp->r_prev_rp);
      rp->r_prev_rp = NULL;
      rp->r_restarts += 1;

      if(rs_verbose)
          printf("RS: %s completed restart\n", srv_to_string(rp));
  }
  rp->r_next_rp = NULL;
}

/*===========================================================================*
 *			     kill_service_debug				     *
 *===========================================================================*/
int kill_service_debug(file, line, rp, errstr, err)
char *file;
int line;
struct rproc *rp;
char *errstr;
int err;
{
/* Crash a system service and don't let it restart. */
  if(errstr && !shutting_down) {
      printf("RS: %s (error %d)\n", errstr, err);
  }
  rp->r_flags |= RS_EXITING;				/* expect exit */
  crash_service_debug(file, line, rp);			/* simulate crash */

  return err;
}

/*===========================================================================*
 *			    crash_service_debug				     *
 *===========================================================================*/
int crash_service_debug(file, line, rp)
char *file;
int line;
struct rproc *rp;
{
/* Simluate a crash in a system service. */
  struct rprocpub *rpub;

  rpub = rp->r_pub;

  if(rs_verbose)
      printf("RS: %s %skilled at %s:%d\n", srv_to_string(rp),
          rp->r_flags & RS_EXITING ? "lethally " : "", file, line);

  /* RS should simply exit() directly. */
  if(rpub->endpoint == RS_PROC_NR) {
      exit(1);
  }

  return sys_kill(rpub->endpoint, SIGKILL);
}

/*===========================================================================*
 *			  cleanup_service_debug				     *
 *===========================================================================*/
void cleanup_service_debug(file, line, rp)
char *file;
int line;
struct rproc *rp;
{
  struct rprocpub *rpub;
  int detach, cleanup_script;
  int s;

  rpub = rp->r_pub;

  if(!(rp->r_flags & RS_DEAD)) {
      if(rs_verbose)
          printf("RS: %s marked for cleanup at %s:%d\n", srv_to_string(rp),
              file, line);

      /* Like free_slot, withdraw only reciprocal links that are still
       * owned by this slot. A delayed cleanup must not unlink a newer
       * independent replica or update instance. */
      if (rp->r_next_rp && rp->r_next_rp->r_prev_rp == rp)
          rp->r_next_rp->r_prev_rp = NULL;
      if (rp->r_prev_rp && rp->r_prev_rp->r_next_rp == rp)
          rp->r_prev_rp->r_next_rp = NULL;
      if (rp->r_new_rp && rp->r_new_rp->r_old_rp == rp)
          rp->r_new_rp->r_old_rp = NULL;
      if (rp->r_old_rp && rp->r_old_rp->r_new_rp == rp)
          rp->r_old_rp->r_new_rp = NULL;
      rp->r_next_rp = rp->r_prev_rp = NULL;
      rp->r_new_rp = rp->r_old_rp = NULL;
      rp->r_flags |= RS_DEAD;

      /* Make sure the service can no longer run and unblock IPC callers. */
      sys_privctl(rpub->endpoint, SYS_PRIV_DISALLOW, NULL);
      sys_privctl(rpub->endpoint, SYS_PRIV_CLEAR_IPC_REFS, NULL);
      rp->r_flags &= ~RS_ACTIVE;

      /* Send a late reply if there is any pending. */
      late_reply(rp, OK);

      return;
  }

  cleanup_script = rp->r_flags & RS_CLEANUP_SCRIPT;
  detach = rp->r_flags & RS_CLEANUP_DETACH;

  /* Cleanup the service when not detaching. */
  if(!detach) {
      if(rs_verbose)
          printf("RS: %s cleaned up at %s:%d\n", srv_to_string(rp),
              file, line);

      /* Tell scheduler this process is finished */
      if ((s = sched_stop(rp->r_scheduler, rpub->endpoint)) != OK) {
            printf("RS: warning: scheduler won't give up process: %d\n", s);
      }

      /* Ask PM to exit the service */
      if(rp->r_pid <= 0) {
          printf("RS: warning: refusing nonpositive service pid\n");
          return;
      }
      else {
          s = srv_kill(rp->r_pid, SIGKILL);
          if (s != OK && s != ESRCH) {
              /* Keep ownership of the process slot and retry cleanup.
               * A failed PM request does not prove that the service died. */
              printf("RS: warning: service termination failed: %d\n", s);
              return;
          }
      }
  }

  /* See if we need to run a script now. */
  if(cleanup_script) {
      rp->r_flags &= ~RS_CLEANUP_SCRIPT;
      s = run_script(rp);
      if(s != OK) {
          printf("RS: warning: cannot run cleanup script: %d\n", s);
      }
  }

  if(detach) {
      /* Detach service when asked to. */
      detach_service(rp);
  }
  else {
      /* Free slot otherwise, unless we're about to reuse it */
      if (!(rp->r_flags & RS_REINCARNATE))
          free_slot(rp);
  }
}

/*===========================================================================*
 *			     detach_service_debug			     *
 *===========================================================================*/
void detach_service_debug(file, line, rp)
char *file;
int line;
struct rproc *rp;
{
/* Detach the given system service. */
  static unsigned long detach_counter = 0;
  char label[RS_MAX_LABEL_LEN];
  struct rprocpub *rpub;

  rpub = rp->r_pub;

  /* Publish a new unique label for the system service. */
  rpub->label[RS_MAX_LABEL_LEN-1] = '\0';
  strcpy(label, rpub->label);
  if (rs_detach_label_format(rpub->label, ++detach_counter, label) != 0)
      panic("RS: detached service label counter exhausted");
  ds_publish_label(rpub->label, rpub->endpoint, DSF_OVERWRITE);

  if(rs_verbose)
      printf("RS: %s detached at %s:%d\n", srv_to_string(rp),
          file, line);

  /* Allow the service to run. */
  rp->r_flags = RS_IN_USE | RS_ACTIVE;
  rpub->sys_flags &= ~(SF_CORE_SRV|SF_DET_RESTART);
  rp->r_period = 0;
  rpub->dev_nr = 0;
  rpub->nr_domain = 0;
  sys_privctl(rpub->endpoint, SYS_PRIV_ALLOW, NULL);
}

/*===========================================================================*
 *				create_service				     *
 *===========================================================================*/
#if defined(__x86_64__) && defined(__LP64__)
/* A temporary image belongs to this start attempt only. Shared retained
 * images are managed by the existing SF_USE_COPY/free_slot path. */
static void
release_native_service_image(struct rproc *rp, int *temporary)
{
  if (*temporary) {
      free_exec(rp);
      *temporary = 0;
  }
}

static int
prepare_native_service_image(struct rproc *rp, int use_copy, int *temporary,
    char **envp, struct rs_exec_frame *frame)
{
  int r;
  *temporary = 0;
  if (!use_copy) {
      r = read_exec(rp);
      if (r != OK) return r;
      *temporary = 1;
  }
  r = rs_native_prepare_exec(rp->r_exec, rp->r_exec_len, rp->r_argv,
      envp, frame);
  if (r != OK) release_native_service_image(rp, temporary);
  return r;
}
#endif

int create_service(struct rproc *rp, int publish_pending)
{
/* Create the given system service. */
  int child_proc_nr_e, child_proc_nr_n;		/* child process slot */
  pid_t child_pid;				/* child's process id */
  int s, use_copy, has_replica;
#if defined(__x86_64__) && defined(__LP64__)
  int temporary = 0;
  struct rs_exec_frame frame = {0};
#endif
  extern char **environ;
  struct rprocpub *rpub;

  rpub = rp->r_pub;
  use_copy= (rpub->sys_flags & SF_USE_COPY);
  has_replica= (rp->r_old_rp
      || (rp->r_prev_rp && !(rp->r_prev_rp->r_flags & RS_TERMINATED)));

  /* Do we need an existing replica to create the service? */
  if(!has_replica && (rpub->sys_flags & SF_NEED_REPL)) {
      printf("RS: unable to create service '%s' without a replica\n",
          rpub->label);
      free_slot(rp);
      return(EPERM);
  }

  /* Do we need an in-memory copy to create the service? */
  if(!use_copy && (rpub->sys_flags & SF_NEED_COPY)) {
      printf("RS: unable to create service '%s' without an in-memory copy\n",
          rpub->label);
      free_slot(rp);
      return(EPERM);
  }

  /* Do we have a copy or a command to create the service? */
  if(!use_copy && !strcmp(rp->r_cmd, "")) {
      printf("RS: unable to create service '%s' without a copy or command\n",
          rpub->label);
      free_slot(rp);
      return(EPERM);
  }

#if defined(__x86_64__) && defined(__LP64__)
  /* Read and validate before acquiring any child, privileges or resources.
   * Transfer exact private bytes to the detached native VM loader. */
  s = prepare_native_service_image(rp, use_copy, &temporary, environ, &frame);
  if (s != OK) {
      printf("RS: preparing service image failed: %d\n", s);
      free_slot(rp);
      return s;
  }
  s = rs_native_preflight_service(rp->r_uid, 0);
  if (s == OK)
      s = rs_native_stage_service(rp->r_exec, rp->r_exec_len, &frame);
  if (s != OK) {
      printf("RS: native service image transaction stopped: %d\n", s);
      rs_native_release_frame(&frame);
      release_native_service_image(rp, &temporary);
      free_slot(rp);
      return s;
  }
#endif

  /* Now fork and branch for parent and child process (and check for error).
   * After fork()ing, we need to pin RS memory again or pagefaults will occur
   * on future writes.
   */
  if(rs_verbose)
      printf("RS: forking child with srv_fork()...\n");
  child_pid= srv_fork_endpoint(rp->r_uid, 0, &child_proc_nr_e);	/* Force group to wheel for now */
  if(child_pid <= 0) {
      printf("RS: srv_fork() failed (error %d)\n", child_pid);
#if defined(__x86_64__) && defined(__LP64__)
      rs_native_release_frame(&frame);
      release_native_service_image(rp, &temporary);
#endif
      free_slot(rp);
      return(child_pid < 0 ? child_pid : EIO);
  }

  /* There is now a child process. Update the system process table. */
  child_proc_nr_n = _ENDPOINT_P(child_proc_nr_e);
  rp->r_flags = RS_IN_USE;			/* mark slot in use */
  rpub->endpoint = child_proc_nr_e;		/* set child endpoint */
  rp->r_pid = child_pid;			/* set child pid */
  rp->r_check_tm = 0;				/* not checked yet */
  rp->r_alive_tm = getticks(); 			/* currently alive */
  rp->r_stop_tm = 0;				/* not exiting yet */
  rp->r_backoff = 0;				/* not to be restarted */
  rproc_ptr[child_proc_nr_n] = rp;		/* mapping for fast access */
  rpub->in_use = TRUE;				/* public entry is now in use */

  /* Set and synch the privilege structure for the new service. */
  if ((s = sys_privctl(child_proc_nr_e, SYS_PRIV_SET_SYS, &rp->r_priv)) != OK
	|| (s = sys_getpriv(&rp->r_priv, child_proc_nr_e)) != OK) {
	printf("RS: unable to set privilege structure: %d\n", s);
#if defined(__x86_64__) && defined(__LP64__)
	rs_native_release_frame(&frame);
	release_native_service_image(rp, &temporary);
#endif
	cleanup_service(rp);
	vm_memctl(RS_PROC_NR, VM_RS_MEM_PIN, 0, 0);
	return s;
  }

  /* Set the scheduler for this process */
  if ((s = sched_init_proc(rp)) != OK) {
	printf("RS: unable to start scheduling: %d\n", s);
#if defined(__x86_64__) && defined(__LP64__)
	rs_native_release_frame(&frame);
	release_native_service_image(rp, &temporary);
#endif
	cleanup_service(rp);
	vm_memctl(RS_PROC_NR, VM_RS_MEM_PIN, 0, 0);
	return s;
  }

  /* Copy the executable image into the child process. If no copy exists,
   * allocate one and free it right after exec completes.
   */
  if(use_copy) {
      if(rs_verbose)
          printf("RS: %s uses an in-memory copy\n",
              srv_to_string(rp));
  }
#if !defined(__x86_64__) || !defined(__LP64__)
  else {
      if ((s = read_exec(rp)) != OK) {
          printf("RS: read_exec failed: %d\n", s);
          cleanup_service(rp);
          vm_memctl(RS_PROC_NR, VM_RS_MEM_PIN, 0, 0);
          return s;
      }
  }
#endif
  if(rs_verbose)
        printf("RS: execing child with srv_execve()...\n");
#if defined(__x86_64__) && defined(__LP64__)
  s = rs_native_exec_prepared(child_proc_nr_e, rp->r_exec, rp->r_exec_len,
        rpub->proc_name, &frame);
  rs_native_release_frame(&frame);
  release_native_service_image(rp, &temporary);
#else
  s = srv_execve(child_proc_nr_e, rp->r_exec, rp->r_exec_len, rpub->proc_name,
        rp->r_argv, environ);
  if(!use_copy) {
        /* The temporary image is no longer needed, even if exec failed. */
        free_exec(rp);
  }
#endif
  {
      int pin = vm_memctl(RS_PROC_NR, VM_RS_MEM_PIN, 0, 0);
      if (s == OK && pin != OK) s = pin;
  }
  if (s != OK) {
        printf("RS: srv_execve failed: %d\n", s);
        cleanup_service(rp);
        return s;
  }
  /* A normal start publishes its endpoint before waiting on VFS.
   * In particular, VFS may be waiting for MFS to learn the replacement
   * endpoint of a dead driver. Unpublished replicas still require the
   * existing barrier here because they will not take the publish path.
   */
  if (!publish_pending && (s = sync_vfs_fork()) != OK) {
      printf("RS: fork synchronization with VFS failed: %d\n", s);
      cleanup_service(rp);
      return s;
  }

  /* If this is a RS instance, pin memory. */
  if(rp->r_priv.s_flags & ROOT_SYS_PROC) {
      if(rs_verbose)
          printf("RS: pinning memory of RS instance %s\n", srv_to_string(rp));

      s = vm_memctl(rpub->endpoint, VM_RS_MEM_PIN, 0, 0);
      if(s != OK) {
          printf("vm_memctl failed: %d\n", s);
          cleanup_service(rp);
          return s;
      }
  }

  /* If this is a VM instance, let VM know now. */
  if(rp->r_priv.s_flags & VM_SYS_PROC) {
      struct rproc *rs_rp;
      struct rproc **rs_rps;
      int i, nr_rs_rps;

      if(rs_verbose)
          printf("RS: informing VM of instance %s\n", srv_to_string(rp));

      s = vm_memctl(rpub->endpoint, VM_RS_MEM_MAKE_VM, 0, 0);
      if(s != OK) {
          printf("vm_memctl failed: %d\n", s);
          cleanup_service(rp);
          return s;
      }

      /* VM may start actually pinning memory for us only now.
       * Ask again for all our instances.
       */
      rs_rp = rproc_ptr[_ENDPOINT_P(RS_PROC_NR)];
      get_service_instances(rs_rp, &rs_rps, &nr_rs_rps);
      for(i=0;i<nr_rs_rps;i++) {
          vm_memctl(rs_rps[i]->r_pub->endpoint, VM_RS_MEM_PIN, 0, 0);
      }
  }

  /* Tell VM about allowed calls. */
  if ((s = vm_set_priv(rpub->endpoint, &rpub->vm_call_mask[0], TRUE)) != OK) {
      printf("RS: vm_set_priv failed: %d\n", s);
      cleanup_service(rp);
      return s;
  }

  if(rs_verbose)
      printf("RS: %s created\n", srv_to_string(rp));

  return OK;
}

/*===========================================================================*
 *				clone_service				     *
 *===========================================================================*/
int clone_service(struct rproc *rp, int instance_flag, int init_flags)
{
/* Clone the given system service instance. */
  struct rproc *replica_rp;
  struct rprocpub *replica_rpub;
  struct rproc **rp_link;
  struct rproc **replica_link;
  struct rproc *rs_rp;
  int rs_flags;
  int r;

  if(rs_verbose)
      printf("RS: %s creating a replica\n", srv_to_string(rp));

  /* VM can only reliably support one replica at the time for now.
   * XXX TO-DO: Fix VM's rs_memctl_make_vm_instance to allow multiple replicas.
   */
  if(rp->r_pub->endpoint == VM_PROC_NR && instance_flag == LU_SYS_PROC
      && rp->r_next_rp) {
      cleanup_service_now(rp->r_next_rp);
      rp->r_next_rp = NULL;
  }

  /* Clone slot. */
  if((r = clone_slot(rp, &replica_rp)) != OK) {
      return r;
  }
  replica_rpub = replica_rp->r_pub;

  /* Clone is a live updated or restarted service instance? */
  if(instance_flag == LU_SYS_PROC) {
      rp_link = &rp->r_new_rp;
      replica_link = &replica_rp->r_old_rp;
  }
  else {
      rp_link = &rp->r_next_rp;
      replica_link = &replica_rp->r_prev_rp;
  }
  replica_rp->r_priv.s_flags |= instance_flag;
  replica_rp->r_priv.s_init_flags |= init_flags;

  /* Link the two slots. */
  *rp_link = replica_rp;
  *replica_link = rp;

  /* Create a new replica of the service. */
  r = create_service(replica_rp, FALSE /* no publication */);
  if(r != OK) {
      *rp_link = NULL;
      return r;
  }

  /* If this instance is for restarting RS, set up a backup signal manager. */
  rs_flags = (ROOT_SYS_PROC | RST_SYS_PROC);
  if((replica_rp->r_priv.s_flags & rs_flags) == rs_flags) {
      rs_rp = rproc_ptr[_ENDPOINT_P(RS_PROC_NR)];

      /* Update signal managers. */
      r = update_sig_mgrs(rs_rp, SELF, replica_rpub->endpoint);
      if(r == OK) {
          r = update_sig_mgrs(replica_rp, SELF, NONE);
      }
      if(r != OK) {
          *rp_link = NULL;
          return kill_service(replica_rp, "update_sig_mgrs failed", r);
      }
  }

  return OK;
}

/*===========================================================================*
 *				publish_service				     *
 *===========================================================================*/
int publish_service(rp)
struct rproc *rp;				/* pointer to service slot */
{
/* Publish a service. */
  int r;
  struct rprocpub *rpub;
  struct rs_pci pci_acl;

  rpub = rp->r_pub;

  /* Register label with DS. */
  r = ds_publish_label(rpub->label, rpub->endpoint, DSF_OVERWRITE);
  if (r != OK) {
      return kill_service(rp, "ds_publish_label call failed", r);
  }

  /* Publish first so a filesystem waiting on a replacement driver can
   * receive the endpoint update. Wait for PM's fork message to reach VFS
   * before mapping or enabling the new service. */
  if ((r = sync_vfs_fork()) != OK)
      return kill_service(rp, "service fork synchronization failed", r);

  /* If the service is a driver, map it. */
  if (rpub->dev_nr > 0 || rpub->nr_domain > 0) {
      if ((r = mapdriver(rpub->label, rpub->dev_nr, rpub->domain,
        rpub->nr_domain)) != OK) {
          return kill_service(rp, "couldn't map driver", r);
      }
  }

#if USE_PCI
  /* If PCI properties are set, inform the PCI driver about the new service. */
  if(rpub->pci_acl.rsp_nr_device || rpub->pci_acl.rsp_nr_class) {
      pci_acl = rpub->pci_acl;
      strcpy(pci_acl.rsp_label, rpub->label);
      pci_acl.rsp_endpoint= rpub->endpoint;

      r = pci_set_acl(&pci_acl);
      if (r != OK) {
          return kill_service(rp, "pci_set_acl call failed", r);
      }
  }
#endif /* USE_PCI */

  if (rpub->devman_id != 0) {
      r = device_manager_request(rpub, DEVMAN_BIND);
      if (r != OK)
          return kill_service(rp, "devman bind device failed", r);
  }

  if(rs_verbose)
      printf("RS: %s published\n", srv_to_string(rp));

  return OK;
}

/*===========================================================================*
 *			      unpublish_service				     *
 *===========================================================================*/
int unpublish_service(rp)
struct rproc *rp;				/* pointer to service slot */
{
/* Unpublish a service. */
  struct rprocpub *rpub;
  int r, result;

  rpub = rp->r_pub;
  result = OK;

  /* Unregister label with DS. */
  r = ds_delete_label(rpub->label);
  if (r != OK && !shutting_down) {
     printf("RS: ds_delete_label call failed (error %d)\n", r);
     result = r;
  }

  /* No need to inform VFS and VM, cleanup is done on exit automatically. */

#if USE_PCI
  /* If PCI properties are set, inform the PCI driver. */
  if(rpub->pci_acl.rsp_nr_device || rpub->pci_acl.rsp_nr_class) {
      r = pci_del_acl(rpub->endpoint);
      if (r != OK && !shutting_down) {
          printf("RS: pci_del_acl call failed (error %d)\n", r);
          if (result == OK)
              result = r;
      }
  }
#endif /* USE_PCI */

  if (rpub->devman_id != 0) {
      r = device_manager_request(rpub, DEVMAN_UNBIND);
      if (r != OK) {
          printf("RS: devman unbind device failed (error %d)\n", r);
          if (result == OK)
              result = r;
      }
  }

  if(rs_verbose && result == OK)
      printf("RS: %s unpublished\n", srv_to_string(rp));

  return result;
}

/*===========================================================================*
 *				run_service				     *
 *===========================================================================*/
int run_service(struct rproc *rp, int init_type, int init_flags)
{
/* Let a newly created service run. */
  struct rprocpub *rpub;
  int s;

  rpub = rp->r_pub;

  /* Allow the service to run. */
  if ((s = sys_privctl(rpub->endpoint, SYS_PRIV_ALLOW, NULL)) != OK) {
      return kill_service(rp, "unable to allow the service to run",s);
  }

  /* Initialize service. */
  if((s = init_service(rp, init_type, init_flags)) != OK) {
      return kill_service(rp, "unable to initialize service", s);
  }

  if(rs_verbose)
      printf("RS: %s allowed to run\n", srv_to_string(rp));

  return OK;
}

/*===========================================================================*
 *				start_service				     *
 *===========================================================================*/
int start_service(struct rproc *rp, int init_flags)
{
/* Start a system service. */
  int r;
  struct rprocpub *rpub;

  rpub = rp->r_pub;

  /* Create and make active. */
  rp->r_priv.s_init_flags |= init_flags;
  r = create_service(rp, TRUE /* publish next */);
  if(r != OK) {
      return r;
  }
  activate_service(rp, NULL);

  /* Publish service properties. */
  r = publish_service(rp);
  if (r != OK) {
      return r;
  }

  /* Run. */
  r = run_service(rp, SEF_INIT_FRESH, init_flags);
  if(r != OK) {
      return r;
  }

  if(rs_verbose)
      printf("RS: %s started with major %d\n", srv_to_string(rp),
          rpub->dev_nr);

  return OK;
}

/*===========================================================================*
 *				stop_service				     *
 *===========================================================================*/
void stop_service(struct rproc *rp,int how)
{
  struct rprocpub *rpub;
  int signo;

  rpub = rp->r_pub;

  /* Try to stop the system service. First send a SIGTERM signal to ask the
   * system service to terminate. If the service didn't install a signal 
   * handler, it will be killed. If it did and ignores the signal, we'll
   * find out because we record the time here and send a SIGKILL.
   */
  if(rs_verbose)
      printf("RS: %s signaled with SIGTERM\n", srv_to_string(rp));

  signo = rpub->endpoint != RS_PROC_NR ? SIGTERM : SIGHUP; /* SIGHUP for RS. */

  rp->r_flags |= how;				/* what to on exit? */
  sys_kill(rpub->endpoint, signo);		/* first try friendly */
  rp->r_stop_tm = getticks(); 			/* record current time */
}

/*===========================================================================*
 *			      activate_service				     *
 *===========================================================================*/
void activate_service(struct rproc *rp, struct rproc *ex_rp)
{
/* Activate a service instance and deactivate another one if requested. */

  if(ex_rp && (ex_rp->r_flags & RS_ACTIVE) ) {
      ex_rp->r_flags &= ~RS_ACTIVE;
      if(rs_verbose)
          printf("RS: %s becomes inactive\n", srv_to_string(ex_rp));
  }

  if(! (rp->r_flags & RS_ACTIVE) ) {
      rp->r_flags |= RS_ACTIVE;
      if(rs_verbose)
          printf("RS: %s becomes active\n", srv_to_string(rp));
  }
}

/*===========================================================================*
 *			      reincarnate_service			     *
 *===========================================================================*/
void reincarnate_service(struct rproc *old_rp)
{
/* Restart a service as if it were never started before. */
  struct rproc *rp;
  int r, restarts;

  if ((r = clone_slot(old_rp, &rp)) != OK) {
      printf("RS: Failed to clone the slot: %d\n", r);
      return;
  }

  /* The clone is not registered: it has no child endpoint yet.
   * create_service() installs its registry entry only after a real fork.
   * The original slot remains owned by the independent cleanup path. */
  rp->r_flags = RS_IN_USE;

  restarts = rp->r_restarts;
  r = start_service(rp, SEF_INIT_FRESH);
  if (r == OK)
      rp->r_restarts = restarts + 1;
}

/*===========================================================================*
 *			      terminate_service				     *
 *===========================================================================*/
void terminate_service(struct rproc *rp)
{
/* Handle a termination event for a system service. */
  struct rproc **rps;
  struct rprocpub *rpub;
  int nr_rps, norestart;
  int i, r;

  rpub = rp->r_pub;

  if(rs_verbose)
     printf("RS: %s terminated\n", srv_to_string(rp));

  /* Deal with failures during initialization. */
  if(rp->r_flags & RS_INITIALIZING) {
      /* If updating, rollback. */
      if(SRV_IS_UPDATING(rp)) {
          printf("RS: update failed: state transfer failed. Rolling back...\n");
          end_update(rp->r_init_err, RS_REPLY);
          rp->r_init_err = ERESTART;
          return;
      }

      if (rpub->sys_flags & SF_NO_BIN_EXP) {
          /* If service was deliberately started with binary exponential offset
	   * disabled, we're going to assume we want to refresh a service upon
	   * failure.
	   */
          if(rs_verbose)
              printf("RS: service '%s' exited during initialization; "
		     "refreshing\n", rpub->label);
          rp->r_flags |= RS_REFRESHING; /* restart initialization. */
      } else {
          if(rs_verbose)
              printf("RS: service '%s' exited during initialization; "
                     "exiting\n", rpub->label);
          rp->r_flags |= RS_EXITING; /* don't restart. */
      }
  }

  /* If an update process is in progress, end it before doing anything else.
   * This is to be on the safe side, since there may be some weird dependencies
   * with services under update, while we perform recovery actions.
   */
  if(RUPDATE_IS_UPDATING()) {
      printf("RS: aborting the update after a crash...\n");
      abort_update_proc(ERESTART);
  }

  /* Force exit when no restart is requested. */
  norestart = !(rp->r_flags & RS_EXITING) && (rp->r_pub->sys_flags & SF_NORESTART);
  if(norestart) {
      rp->r_flags |= RS_EXITING;
      if((rp->r_pub->sys_flags & SF_DET_RESTART)
          && (rp->r_restarts < MAX_DET_RESTART)) {
          /* Detach at cleanup time. */
          rp->r_flags |= RS_CLEANUP_DETACH;
      }
      if(rp->r_script[0] != '\0') {
          /* Run script at cleanup time. */
          rp->r_flags |= RS_CLEANUP_SCRIPT;
      }
  }

  if (rp->r_flags & RS_EXITING) {
      /* If a core system service is exiting, we are in trouble. */
      if ((rp->r_pub->sys_flags & SF_CORE_SRV) && !shutting_down) {
          printf("core system service died: %s\n", srv_to_string(rp));
	  _exit(1);
      }

      /* If this service was scheduled for the update, abort the update now. */
      if(SRV_IS_UPD_SCHEDULED(rp)) {
          printf("RS: aborting the scheduled update, one of the services part of it is exiting...\n");
          abort_update_proc(EDEADSRCDST);
      }

      /* See if a late reply has to be sent. */
      r = (rp->r_caller_request == RS_DOWN
          || (rp->r_caller_request == RS_REFRESH && norestart) ? OK : EDEADEPT);
      /* Do not acknowledge successful RS_DOWN before the unpublish
       * operation has actually returned. Preserve an earlier failure. */
      i = unpublish_service(rp);
      if (r == OK)
          r = i;
      late_reply(rp, r);

      /* Cleanup all the instances of the service. */
      get_service_instances(rp, &rps, &nr_rps);
      for(i=0;i<nr_rps;i++) {
          cleanup_service(rps[i]);
      }

      /* If the service is reincarnating, its slot has not been cleaned up.
       * Check for this flag now, and attempt to start the service again.
       * If this fails, start_service() itself will perform cleanup.
       */
      if (rp->r_flags & RS_REINCARNATE) {
          rp->r_flags &= ~RS_REINCARNATE;
          reincarnate_service(rp);
      }
  }
  else if(rp->r_flags & RS_REFRESHING) {
      /* Restart service. */
      restart_service(rp);
  }
  else {
      /* Determine what to do. If this is the first unexpected 
       * exit, immediately restart this service. Otherwise use
       * a binary exponential backoff.
       */
      if (rp->r_restarts > 0) {
          if (!(rpub->sys_flags & SF_NO_BIN_EXP)) {
              rp->r_backoff = 1 << MIN(rp->r_restarts,(BACKOFF_BITS-2));
              rp->r_backoff = MIN(rp->r_backoff,MAX_BACKOFF); 
              if ((rpub->sys_flags & SF_USE_COPY) && rp->r_backoff > 1)
                  rp->r_backoff= 1;
	  }
	  else {
              rp->r_backoff = 1;
	  }
          return;
      }

      /* Restart service. */
      restart_service(rp);
  }
}

/*===========================================================================*
 *				run_script				     *
 *===========================================================================*/
static int run_script(struct rproc *rp)
{
	int r, endpoint;
	pid_t pid;
	char *reason;
	char incarnation_str[20];	/* Enough for a counter? */
	char *envp[1] = { NULL };
	struct rprocpub *rpub;

	rpub = rp->r_pub;
	if (rp->r_flags & RS_REFRESHING)
		reason= "restart";
	else if (rp->r_flags & RS_NOPINGREPLY)
		reason= "no-heartbeat";
	else reason= "terminated";
	snprintf(incarnation_str, sizeof(incarnation_str), "%d", rp->r_restarts);

 	if(rs_verbose) {
		printf("RS: %s:\n", srv_to_string(rp));
		printf("RS:     calling script '%s'\n", rp->r_script);
		printf("RS:     reason: '%s'\n", reason);
		printf("RS:     incarnation: '%s'\n", incarnation_str);
	}

	pid= fork();
	switch(pid)
	{
	case -1:
		return errno;
	case 0:
		execle(_PATH_BSHELL, "sh", rp->r_script, rpub->label, reason,
			incarnation_str, (char*) NULL, envp);
		printf("RS: run_script: execl '%s' failed: %s\n",
			rp->r_script, strerror(errno));
		exit(1);
	default:
		/* Set the privilege structure for the child process. */
		if ((r = getprocnr(pid, &endpoint)) != 0)
			panic("unable to get child endpoint: %d", r);
		if ((r = sys_privctl(endpoint, SYS_PRIV_SET_USER, NULL))
			!= OK) {
			return kill_service(rp,"can't set script privileges",r);
		}
		/* Set the script's privileges on other servers. */
		vm_set_priv(endpoint, NULL, FALSE);
		if ((r = vm_set_priv(endpoint, NULL, FALSE)) != OK) {
			return kill_service(rp,"can't set script VM privs",r);
		}
		/* Allow the script to run. */
		if ((r = sys_privctl(endpoint, SYS_PRIV_ALLOW, NULL)) != OK) {
			return kill_service(rp,"can't let the script run",r);
		}
		/* Pin RS memory again after fork()ing. */
		vm_memctl(RS_PROC_NR, VM_RS_MEM_PIN, 0, 0);
	}
	return OK;
}

/*===========================================================================*
 *			      restart_service				     *
 *===========================================================================*/
void restart_service(struct rproc *rp)
{
/* Restart service via a recovery script or directly. */
  struct rproc *replica_rp;
  int r;

  /* See if a late reply has to be sent. */
  late_reply(rp, OK);

  /* Run a recovery script if available. */
  if (rp->r_script[0] != '\0') {
      r = run_script(rp);
      if(r != OK) {
          kill_service(rp, "unable to run script", errno);
      }
      return;
  }

  /* Restart directly. We need a replica if not already available. */
  if(rp->r_next_rp == NULL) {
      /* Create the replica. */
      r = clone_service(rp, RST_SYS_PROC, 0);
      if(r != OK) {
          kill_service(rp, "unable to clone service", r);
          return;
      }
  }
  replica_rp = rp->r_next_rp;

  /* Update the service into the replica. */
  r = update_service(&rp, &replica_rp, RS_SWAP, 0);
  if(r != OK) {
      kill_service(rp, "unable to update into new replica", r);
      return;
  }

  /* Let the new replica run. */
  r = run_service(replica_rp, SEF_INIT_RESTART, 0);
  if(r != OK) {
      kill_service(rp, "unable to let the replica run", r);
      return;
  }

  /* See if the old version needs to be detached. */
  if((rp->r_pub->sys_flags & SF_DET_RESTART)
      && (rp->r_restarts < MAX_DET_RESTART)) {
      rp->r_flags |= RS_CLEANUP_DETACH;
  }

  if(rs_verbose)
      printf("RS: %s restarted into %s\n",
          srv_to_string(rp), srv_to_string(replica_rp));
}

/*===========================================================================*
 *		         inherit_service_defaults			     *
 *===========================================================================*/
void inherit_service_defaults(def_rp, rp)
struct rproc *def_rp;
struct rproc *rp;
{
  struct rprocpub *def_rpub;
  struct rprocpub *rpub;
  int i;

  def_rpub = def_rp->r_pub;
  rpub = rp->r_pub;

  /* Device, domain, and PCI settings. These properties cannot change. */
  rpub->dev_nr = def_rpub->dev_nr;
  rpub->nr_domain = def_rpub->nr_domain;
  for (i = 0; i < def_rpub->nr_domain; i++)
	rpub->domain[i] = def_rpub->domain[i];
  rpub->pci_acl = def_rpub->pci_acl;

  /* Immutable system and privilege flags. */
  rpub->sys_flags &= ~IMM_SF;
  rpub->sys_flags |= (def_rpub->sys_flags & IMM_SF);
  rp->r_priv.s_flags &= ~IMM_F;
  rp->r_priv.s_flags |= (def_rp->r_priv.s_flags & IMM_F);

  /* Allowed traps. They cannot change. */
  rp->r_priv.s_trap_mask = def_rp->r_priv.s_trap_mask;
}

/*===========================================================================*
 *		           get_service_instances			     *
 *===========================================================================*/
void get_service_instances(rp, rps, length)
struct rproc *rp;
struct rproc ***rps;
int *length;
{
/* Retrieve all the service instances of a given service. */
  static struct rproc *instances[5];
  int nr_instances;

  nr_instances = 0;
  instances[nr_instances++] = rp;
  if(rp->r_prev_rp) instances[nr_instances++] = rp->r_prev_rp;
  if(rp->r_next_rp) instances[nr_instances++] = rp->r_next_rp;
  if(rp->r_old_rp) instances[nr_instances++] = rp->r_old_rp;
  if(rp->r_new_rp) instances[nr_instances++] = rp->r_new_rp;

  *rps = instances;
  *length = nr_instances;
}

/*===========================================================================*
 *				share_exec				     *
 *===========================================================================*/
void share_exec(rp_dst, rp_src)
struct rproc *rp_dst, *rp_src;
{
  if(rs_verbose)
      printf("RS: %s shares exec image with %s\n",
          srv_to_string(rp_dst), srv_to_string(rp_src));

  /* Share exec image from rp_src to rp_dst. */
  rp_dst->r_exec_len = rp_src->r_exec_len;
  rp_dst->r_exec = rp_src->r_exec;
}

/*===========================================================================*
 *				read_exec				     *
 *===========================================================================*/
int read_exec(rp)
struct rproc *rp;
{
  int e, fd;
  ssize_t n;
  size_t len, done, count;
  char *e_name, *image;
  struct stat sb, after;

  if (rp->r_exec != NULL || rp->r_exec_len != 0)
      return EBUSY;
  e_name = rp->r_argv[0];
  if (rs_verbose)
      printf("RS: service '%s' reads exec image from: %s\n", rp->r_pub->label,
          e_name);

  /* Read the size of the actual opened executable, not a prior path
   * lookup. A service image must be an ordinary file. */
  fd = open(e_name, O_RDONLY | O_NONBLOCK);
  if (fd == -1)
      return -errno;
  image = NULL;
  if (fstat(fd, &sb) != 0) {
      e = -errno;
      goto failed;
  }
  if (!S_ISREG(sb.st_mode) || sb.st_size < 0 ||
      (uintmax_t)sb.st_size < sizeof(Elf_Ehdr)) {
      e = ENOEXEC;
      goto failed;
  }
  if ((uintmax_t)sb.st_size > SIZE_MAX) {
      e = EFBIG;
      goto failed;
  }
  len = (size_t)sb.st_size;
  image = malloc(len);
  if (image == NULL) {
      printf("RS: read_exec: unable to allocate %zu bytes\n", len);
      e = ENOMEM;
      goto failed;
  }

  /* read() may return a short count on a valid file. Keep the image
   * private until every byte has been read; do not narrow ssize_t. */
  done = 0;
  while (done < len) {
      count = len - done;
      if (count > (size_t)SSIZE_MAX)
          count = (size_t)SSIZE_MAX;
      n = read(fd, image + done, count);
      if (n < 0) {
          e = -errno;
          if (e == EINTR)
              continue;
          goto failed;
      }
      if (n == 0 || (size_t)n > count) {
          e = EIO;
          goto failed;
      }
      done += (size_t)n;
  }
  if (fstat(fd, &after) != 0) {
      e = -errno;
      goto failed;
  }
  if (after.st_size != sb.st_size) {
      e = EIO;
      goto failed;
  }
  if (close(fd) != 0) {
      e = -errno;
      free(image);
      return e;
  }
  rp->r_exec = image;
  rp->r_exec_len = len;
  return OK;

failed:
  close(fd);
  free(image);
  return e;
}

/*===========================================================================*
 *				free_exec				     *
 *===========================================================================*/
void free_exec(rp)
struct rproc *rp;
{
/* Free an exec image. */
  int slot_nr, has_shared_exec;
  struct rproc *other_rp;

  /* Search for some other slot sharing the same exec image. */
  has_shared_exec = FALSE;
  for (slot_nr = 0; slot_nr < NR_SYS_PROCS; slot_nr++) {
      other_rp = &rproc[slot_nr];		/* get pointer to slot */
      if (other_rp->r_flags & RS_IN_USE && other_rp != rp
          && other_rp->r_exec == rp->r_exec) {  /* found! */
          has_shared_exec = TRUE;
          break;
      }
  }

  /* If nobody uses our copy of the exec image, we can try to get rid of it. */
  if(!has_shared_exec) {
      if(rs_verbose)
          printf("RS: %s frees exec image\n", srv_to_string(rp));
      free(rp->r_exec);
  }
  else {
      if(rs_verbose)
          printf("RS: %s no longer sharing exec image with %s\n",
              srv_to_string(rp), srv_to_string(other_rp));
  }
  rp->r_exec = NULL;
  rp->r_exec_len = 0;
}

/*===========================================================================*
 *				 stage_edit_input				     *
 *===========================================================================*/
/* Load all client-owned strings before changing a running service.  Keep
 * the existing copy operation, endpoints, bounds and authorization path;
 * a denied or failed transfer must not partially edit live fields. */
int stage_edit_input(const struct rproc *rp, const struct rs_start *rs_start,
    endpoint_t source, struct rs_edit_input *input)
{
  int r, i;
  const struct rprocpub *rpub = rp->r_pub;

  if (rs_start->rss_ipclen == 0 || rs_start->rss_ipclen >= sizeof(input->ipc) ||
      rs_start->rss_nr_control < 0 || rs_start->rss_nr_control > RS_NR_CONTROL)
      return EINVAL;
  if (rs_start->rss_cmdlen == 0 || rs_start->rss_cmdlen >= sizeof(input->cmd) ||
      rs_start->rss_prognamelen >= sizeof(input->progname) ||
      rs_start->rss_scriptlen >= sizeof(input->script))
      return E2BIG;

  memset(input, 0, sizeof(*input));
  r = sys_datacopy(source, (vir_bytes)rs_start->rss_ipc, SELF,
      (vir_bytes)input->ipc, rs_start->rss_ipclen);
  if (r != OK) return r;
  for (i = 0; i < rs_start->rss_nr_control; ++i) {
      r = copy_label(source, rs_start->rss_control[i].l_addr,
          rs_start->rss_control[i].l_len, input->control[i],
          sizeof(input->control[i]));
      if (r != OK) return r;
  }
  r = sys_datacopy(source, (vir_bytes)rs_start->rss_cmd, SELF,
      (vir_bytes)input->cmd, rs_start->rss_cmdlen);
  if (r != OK) return r;
  if (input->cmd[0] != '/') return EINVAL;
  r = sys_datacopy(source, (vir_bytes)rs_start->rss_progname, SELF,
      (vir_bytes)input->progname, rs_start->rss_prognamelen);
  if (r != OK) return r;
  if (!rpub->label[0] && rs_start->rss_label.l_len > 0) {
      r = copy_label(source, rs_start->rss_label.l_addr,
          rs_start->rss_label.l_len, input->label, sizeof(input->label));
      if (r != OK) return r;
  }
  if (rs_start->rss_script != NULL && rs_start->rss_scriptlen > 0 &&
      !(rpub->sys_flags & SF_CORE_SRV)) {
      r = sys_datacopy(source, (vir_bytes)rs_start->rss_script, SELF,
          (vir_bytes)input->script, rs_start->rss_scriptlen);
      if (r != OK) return r;
  }
  return OK;
}

int edit_slot(rp, rs_start, input)
struct rproc *rp;
struct rs_start *rs_start;
const struct rs_edit_input *input;
{
/* Edit a given slot to override existing settings. */
  struct rprocpub *rpub;
  char *label;
  int len;
  int s, i;
  int basic_kc[] =  { SYS_BASIC_CALLS, NULL_C };
  int basic_vmc[] =  { VM_BASIC_CALLS, NULL_C };

  rpub = rp->r_pub;

  /* All input strings were loaded with the ordinary checked transfer
   * before any running service was stopped or slot fields changed. */
  memcpy(rp->r_ipc_list, input->ipc, rs_start->rss_ipclen + 1);

  /* Update IRQs. */
  if(rs_start->rss_nr_irq == RSS_IRQ_ALL) {
      rs_start->rss_nr_irq = 0;
  }
  else {
      rp->r_priv.s_flags |= CHECK_IRQ;
  }
  if (rs_start->rss_nr_irq > NR_IRQ) {
      printf("RS: edit_slot: too many IRQs requested\n");
      return EINVAL;
  }
  rp->r_nr_irq= rp->r_priv.s_nr_irq= rs_start->rss_nr_irq;
  for (i= 0; i<rp->r_priv.s_nr_irq; i++) {
      rp->r_irq_tab[i]= rp->r_priv.s_irq_tab[i]= rs_start->rss_irq[i];
      if(rs_verbose)
          printf("RS: edit_slot: IRQ %d\n", rp->r_priv.s_irq_tab[i]);
  }

  /* Update I/O ranges. */
  if(rs_start->rss_nr_io == RSS_IO_ALL) {
      rs_start->rss_nr_io = 0;
  }
  else {
      rp->r_priv.s_flags |= CHECK_IO_PORT;
  }
  if (rs_start->rss_nr_io > NR_IO_RANGE) {
      printf("RS: edit_slot: too many I/O ranges requested\n");
      return EINVAL;
  }
  rp->r_nr_io_range= rp->r_priv.s_nr_io_range= rs_start->rss_nr_io;
  for (i= 0; i<rp->r_priv.s_nr_io_range; i++) {
      rp->r_priv.s_io_tab[i].ior_base= rs_start->rss_io[i].base;
      rp->r_priv.s_io_tab[i].ior_limit=
          rs_start->rss_io[i].base+rs_start->rss_io[i].len-1;
      rp->r_io_tab[i] = rp->r_priv.s_io_tab[i];
      if(rs_verbose)
          printf("RS: edit_slot: I/O [%x..%x]\n",
              rp->r_priv.s_io_tab[i].ior_base,
              rp->r_priv.s_io_tab[i].ior_limit);
  }

  /* Update kernel call mask. Inherit basic kernel calls when asked to. */
  memcpy(rp->r_priv.s_k_call_mask, rs_start->rss_system,
      sizeof(rp->r_priv.s_k_call_mask));
  if(rs_start->rss_flags & RSS_SYS_BASIC_CALLS) {
      fill_call_mask(basic_kc, NR_SYS_CALLS,
          rp->r_priv.s_k_call_mask, KERNEL_CALL, FALSE);
  }

  /* Update VM call mask. Inherit basic VM calls. */
  memcpy(rpub->vm_call_mask, rs_start->rss_vm,
      sizeof(rpub->vm_call_mask));
  if(rs_start->rss_flags & RSS_VM_BASIC_CALLS) {
      fill_call_mask(basic_vmc, NR_VM_CALLS,
          rpub->vm_call_mask, VM_RQ_BASE, FALSE);
  }

  /* Update control labels. */
  if(rs_start->rss_nr_control > 0) {
      int i;
      if (rs_start->rss_nr_control > RS_NR_CONTROL) {
          printf("RS: edit_slot: too many control labels\n");
          return EINVAL;
      }
      for (i=0; i<rs_start->rss_nr_control; i++)
          memcpy(rp->r_control[i], input->control[i], sizeof(rp->r_control[i]));
      rp->r_nr_control = rs_start->rss_nr_control;

      if (rs_verbose) {
          printf("RS: edit_slot: control labels:");
          for (i=0; i<rp->r_nr_control; i++)
              printf(" %s", rp->r_control[i]);
          printf("\n");
      }
  }

  /* Update signal manager. */
  rp->r_priv.s_sig_mgr = rs_start->rss_sigmgr;

  /* Update scheduling properties if possible. */
  if(rp->r_scheduler != NONE) {
      rp->r_scheduler = rs_start->rss_scheduler;
      rp->r_priority = rs_start->rss_priority;
      rp->r_quantum = rs_start->rss_quantum;
      rp->r_cpu = rs_start->rss_cpu;
  }

  /* Update command and arguments. */
  memcpy(rp->r_cmd, input->cmd, rs_start->rss_cmdlen + 1);

  /* Build cmd dependencies (argv). */
  build_cmd_dep(rp);

  /* Copy in the validated program name. */
  memcpy(rpub->proc_name, input->progname, rs_start->rss_prognamelen + 1);

  /* Update label if not already set. */
  if(!strcmp(rpub->label, "")) {
      if(rs_start->rss_label.l_len > 0) {
          /* RS_UP caller has supplied a custom label for this service. */
          memcpy(rpub->label, input->label, sizeof(rpub->label));
          if(rs_verbose)
              printf("RS: edit_slot: using label (custom) '%s'\n", rpub->label);
      } else {
          /* Default label for the service. */
          label = rpub->proc_name;
          len= strlen(label);
          memcpy(rpub->label, label, len);
          rpub->label[len]= '\0';
          if(rs_verbose)
              printf("RS: edit_slot: using label (from proc_name) '%s'\n",
                  rpub->label);
      }
  }

  /* Update recovery script. */
  if (rs_start->rss_scriptlen > MAX_SCRIPT_LEN-1) return(E2BIG);
  if (rs_start->rss_script != NULL && rs_start->rss_scriptlen > 0
      && !(rpub->sys_flags & SF_CORE_SRV)) {
      memcpy(rp->r_script, input->script, rs_start->rss_scriptlen + 1);
      rpub->sys_flags |= SF_USE_SCRIPT;
  }

  /* Update system flags and in-memory copy. */
  if ((rs_start->rss_flags & RSS_COPY) && !(rpub->sys_flags & SF_USE_COPY)) {
      int exst_cpy;
      struct rproc *rp2;
      struct rprocpub *rpub2;
      exst_cpy = 0;

      if(rs_start->rss_flags & RSS_REUSE) {
          int i;

          for(i = 0; i < NR_SYS_PROCS; i++) {
              rp2 = &rproc[i];
              rpub2 = rproc[i].r_pub;
              if(strcmp(rpub->proc_name, rpub2->proc_name) == 0 &&
                  (rpub2->sys_flags & SF_USE_COPY)) {
                  /* We have found the same binary that's
                   * already been copied */
                  exst_cpy = 1;
                  break;
              }
          }
      }                

      s = OK;
      if(!exst_cpy)
          s = read_exec(rp);
      else
          share_exec(rp, rp2);

      if (s != OK)
          return s;

      rpub->sys_flags |= SF_USE_COPY;
  }
  if (rs_start->rss_flags & RSS_REPLICA) {
      rpub->sys_flags |= SF_USE_REPL;
  }
  if (rs_start->rss_flags & RSS_NO_BIN_EXP) {
      rpub->sys_flags |= SF_NO_BIN_EXP;
  }
  if (rs_start->rss_flags & RSS_DETACH) {
      rpub->sys_flags |= SF_DET_RESTART;
  }
  else {
      rpub->sys_flags &= ~SF_DET_RESTART;
  }
  if (rs_start->rss_flags & RSS_NORESTART) {
      if(rpub->sys_flags & SF_CORE_SRV) {
          return EPERM;
      }
      rpub->sys_flags |= SF_NORESTART;
  }
  else {
      rpub->sys_flags &= ~SF_NORESTART;
  }

  /* Update period. */
  if(rpub->endpoint != RS_PROC_NR) {
      rp->r_period = rs_start->rss_period;
  }

  /* Update restarts. */
  if(rs_start->rss_restarts) {
      rp->r_restarts = rs_start->rss_restarts;
  }

  /* Update number of ASR live updates. */
  if(rs_start->rss_asr_count >= 0) {
      rp->r_asr_count = rs_start->rss_asr_count;
  }

  /* (Re)initialize privilege settings. */
  init_privs(rp, &rp->r_priv);

  return OK;
}

/*===========================================================================*
 *				 init_slot				     *
 *===========================================================================*/
int init_slot(rp, rs_start, source)
struct rproc *rp;
struct rs_start *rs_start;
endpoint_t source;
{
/* Initialize a slot as requested by the client. */
  struct rprocpub *rpub;
  int i, r;
  struct rs_edit_input input;

  rpub = rp->r_pub;

  /* All dynamically created services get the same sys and privilege flags, and
   * allowed traps. Other privilege settings can be specified at runtime. The
   * privilege id is dynamically allocated by the kernel.
   */
  rpub->sys_flags = DSRV_SF;             /* system flags */
  rp->r_priv.s_flags = DSRV_F;           /* privilege flags */
  rp->r_priv.s_init_flags = DSRV_I;      /* init flags */
  rp->r_priv.s_trap_mask = DSRV_T;       /* allowed traps */
  rp->r_priv.s_bak_sig_mgr = NONE;       /* backup signal manager */

  /* Initialize uid. */
  rp->r_uid= rs_start->rss_uid;

  /* Initialize device driver settings. */
  if (rs_start->rss_nr_domain < 0 || rs_start->rss_nr_domain > NR_DOMAIN) {
      printf("RS: init_slot: too many domains\n");
      return EINVAL;
  }

  rpub->dev_nr = rs_start->rss_major;
  rpub->nr_domain = rs_start->rss_nr_domain;
  for (i = 0; i < rs_start->rss_nr_domain; i++)
	rpub->domain[i] = rs_start->rss_domain[i];
  rpub->devman_id = rs_start->devman_id;

  /* Initialize pci settings. */
  if (rs_start->rss_nr_pci_id > RS_NR_PCI_DEVICE) {
      printf("RS: init_slot: too many PCI device IDs\n");
      return EINVAL;
  }
  rpub->pci_acl.rsp_nr_device = rs_start->rss_nr_pci_id;
  for (i= 0; i<rpub->pci_acl.rsp_nr_device; i++) {
      rpub->pci_acl.rsp_device[i].vid= rs_start->rss_pci_id[i].vid;
      rpub->pci_acl.rsp_device[i].did= rs_start->rss_pci_id[i].did;
      rpub->pci_acl.rsp_device[i].sub_vid= rs_start->rss_pci_id[i].sub_vid;
      rpub->pci_acl.rsp_device[i].sub_did= rs_start->rss_pci_id[i].sub_did;
      if(rs_verbose)
          printf("RS: init_slot: PCI %04x/%04x (sub %04x:%04x)\n",
              rpub->pci_acl.rsp_device[i].vid,
              rpub->pci_acl.rsp_device[i].did,
              rpub->pci_acl.rsp_device[i].sub_vid,
              rpub->pci_acl.rsp_device[i].sub_did);
  }
  if (rs_start->rss_nr_pci_class > RS_NR_PCI_CLASS) {
      printf("RS: init_slot: too many PCI class IDs\n");
      return EINVAL;
  }
  rpub->pci_acl.rsp_nr_class= rs_start->rss_nr_pci_class;
  for (i= 0; i<rpub->pci_acl.rsp_nr_class; i++) {
      rpub->pci_acl.rsp_class[i].pciclass=rs_start->rss_pci_class[i].pciclass;
      rpub->pci_acl.rsp_class[i].mask= rs_start->rss_pci_class[i].mask;
      if(rs_verbose)
          printf("RS: init_slot: PCI class %06x mask %06x\n",
              (unsigned int) rpub->pci_acl.rsp_class[i].pciclass,
              (unsigned int) rpub->pci_acl.rsp_class[i].mask);
  }
  
  /* Initialize some fields. */
  rp->r_asr_count = 0;				/* no ASR updates yet */
  rp->r_restarts = 0; 				/* no restarts yet */
  rp->r_old_rp = NULL;			        /* no old version yet */
  rp->r_new_rp = NULL;			        /* no new version yet */
  rp->r_prev_rp = NULL;			        /* no prev replica yet */
  rp->r_next_rp = NULL;			        /* no next replica yet */
  rp->r_exec = NULL;                            /* no in-memory copy yet */
  rp->r_exec_len = 0;
  rp->r_script[0]= '\0';                        /* no recovery script yet */
  rpub->label[0]= '\0';                         /* no label yet */
  rp->r_scheduler = -1;                         /* no scheduler yet */
  rp->r_priv.s_sig_mgr = -1;                    /* no signal manager yet */
  rp->r_map_prealloc_addr = 0;                  /* no preallocated memory */
  rp->r_map_prealloc_len = 0;
  rp->r_init_err = ERESTART;                    /* default init error `*/

  /* Initialize editable slot settings. */
  r = stage_edit_input(rp, rs_start, source, &input);
  if (r != OK) return r;
  return edit_slot(rp, rs_start, &input);
}

/*===========================================================================*
 *				clone_slot				     *
 *===========================================================================*/
int clone_slot(rp, clone_rpp)
struct rproc *rp;
struct rproc **clone_rpp;
{
  int r;
  struct rproc *clone_rp;
  struct rprocpub *rpub, *clone_rpub;
  struct priv source_priv;

  /* Allocate a system service slot for the clone. */
  r = alloc_slot(&clone_rp);
  if(r != OK) {
      printf("RS: clone_slot: unable to allocate a new slot: %d\n", r);
      return r;
  }

  rpub = rp->r_pub;
  clone_rpub = clone_rp->r_pub;

  /* Fetch the current privilege structure before changing either slot.
   * A lost source endpoint is a failed clone, not a fatal RS error.
   * alloc_slot has not published or marked the new slot in use. */
  if ((r = sys_getpriv(&source_priv, rpub->endpoint)) != OK) {
      printf("RS: unable to synch privilege structure: %d\n", r);
      return r;
  }
  rp->r_priv = source_priv;

  /* Shallow copy. */
  *clone_rp = *rp;
  *clone_rpub = *rpub;

  /* Deep copy. */
  clone_rp->r_init_err = ERESTART; /* default init error */
  /* No execution, cleanup, or pending caller state belongs to this
   * new instance. In particular, a failed fork must not reply for the
   * source instance or touch the process registry. */
  clone_rp->r_flags = RS_IN_USE;
  clone_rp->r_caller = NONE;
  clone_rp->r_caller_request = 0;
  clone_rp->r_pid = -1;            /* no pid yet */
  clone_rpub->endpoint = NONE;     /* no endpoint yet */
  clone_rpub->in_use = FALSE;      /* not published yet */
  clone_rp->r_pub = clone_rpub;    /* restore pointer to public entry */
  build_cmd_dep(clone_rp);         /* rebuild cmd dependencies */
  if(clone_rpub->sys_flags & SF_USE_COPY) {
      share_exec(clone_rp, rp);        /* share explicitly retained image */
  } else {
      clone_rp->r_exec = NULL;
      clone_rp->r_exec_len = 0;
  }
  clone_rp->r_old_rp = NULL;	   /* no old version yet */
  clone_rp->r_new_rp = NULL;	   /* no new version yet */
  clone_rp->r_prev_rp = NULL;	   /* no prev replica yet */
  clone_rp->r_next_rp = NULL;	   /* no next replica yet */

  /* Force dynamic privilege id. */
  clone_rp->r_priv.s_flags |= DYN_PRIV_ID;

  /* Clear instance flags. */
  clone_rp->r_priv.s_flags &= ~(LU_SYS_PROC | RST_SYS_PROC);
  clone_rp->r_priv.s_init_flags = 0;

  *clone_rpp = clone_rp;
  return OK;
}

/*===========================================================================*
 *			    swap_slot_pointer				     *
 *===========================================================================*/
static void swap_slot_pointer(struct rproc **rpp, struct rproc *src_rp,
    struct rproc *dst_rp)
{
  if(*rpp == src_rp) {
      *rpp = dst_rp;
  }
  else if(*rpp == dst_rp) {
      *rpp = src_rp;
  }
}

/*===========================================================================*
 *				swap_slot				     *
 *===========================================================================*/
void swap_slot(src_rpp, dst_rpp)
struct rproc **src_rpp;
struct rproc **dst_rpp;
{
/* Swap two service slots. */
  struct rproc *src_rp, *dst_rp;
  struct rprocpub *src_rpub, *dst_rpub;
  struct rproc orig_src_rproc, orig_dst_rproc;
  struct rprocpub orig_src_rprocpub, orig_dst_rprocpub;
  struct rprocupd *prev_rpupd, *rpupd;

  src_rp = *src_rpp;
  dst_rp = *dst_rpp;
  src_rpub = src_rp->r_pub;
  dst_rpub = dst_rp->r_pub;

  /* Save existing data first. */
  orig_src_rproc = *src_rp;
  orig_src_rprocpub = *src_rpub;
  orig_dst_rproc = *dst_rp;
  orig_dst_rprocpub = *dst_rpub;

  /* Swap slots. */
  *src_rp = orig_dst_rproc;
  *src_rpub = orig_dst_rprocpub;
  *dst_rp = orig_src_rproc;
  *dst_rpub = orig_src_rprocpub;

  /* Restore public entries and update descriptors. */
  src_rp->r_pub = orig_src_rproc.r_pub;
  dst_rp->r_pub = orig_dst_rproc.r_pub;
  src_rp->r_upd = orig_src_rproc.r_upd;
  dst_rp->r_upd = orig_dst_rproc.r_upd;

  /* Rebuild command dependencies. */
  build_cmd_dep(src_rp);
  build_cmd_dep(dst_rp);

  /* Swap local slot pointers. */
  swap_slot_pointer(&src_rp->r_prev_rp, src_rp, dst_rp);
  swap_slot_pointer(&src_rp->r_next_rp, src_rp, dst_rp);
  swap_slot_pointer(&src_rp->r_old_rp, src_rp, dst_rp);
  swap_slot_pointer(&src_rp->r_new_rp, src_rp, dst_rp);
  swap_slot_pointer(&dst_rp->r_prev_rp, src_rp, dst_rp);
  swap_slot_pointer(&dst_rp->r_next_rp, src_rp, dst_rp);
  swap_slot_pointer(&dst_rp->r_old_rp, src_rp, dst_rp);
  swap_slot_pointer(&dst_rp->r_new_rp, src_rp, dst_rp);

  /* Swap global slot pointers. */
  RUPDATE_ITER(rupdate.first_rpupd, prev_rpupd, rpupd,
      swap_slot_pointer(&rpupd->rp, src_rp, dst_rp);
  );
  swap_slot_pointer(&rproc_ptr[_ENDPOINT_P(src_rp->r_pub->endpoint)],
      src_rp, dst_rp);
  swap_slot_pointer(&rproc_ptr[_ENDPOINT_P(dst_rp->r_pub->endpoint)],
      src_rp, dst_rp);

  /* Adjust input pointers. */
  *src_rpp = dst_rp;
  *dst_rpp = src_rp;
}

/*===========================================================================*
 *			   lookup_slot_by_label				     *
 *===========================================================================*/
struct rproc* lookup_slot_by_label(char *label)
{
/* Lookup a service slot matching the given label. */
  int slot_nr;
  struct rproc *rp;
  struct rprocpub *rpub;

  for (slot_nr = 0; slot_nr < NR_SYS_PROCS; slot_nr++) {
      rp = &rproc[slot_nr];
      if (!(rp->r_flags & RS_ACTIVE)) {
          continue;
      }
      rpub = rp->r_pub;
      if (strcmp(rpub->label, label) == 0) {
          return rp;
      }
  }

  return NULL;
}

/*===========================================================================*
 *			   lookup_slot_by_pid				     *
 *===========================================================================*/
struct rproc* lookup_slot_by_pid(pid_t pid)
{
/* Lookup a service slot matching the given pid. */
  int slot_nr;
  struct rproc *rp;

  if(pid <= 0) {
      return NULL;
  }

  for (slot_nr = 0; slot_nr < NR_SYS_PROCS; slot_nr++) {
      rp = &rproc[slot_nr];
      if (!(rp->r_flags & RS_IN_USE)) {
          continue;
      }
      if (rp->r_pid == pid) {
          return rp;
      }
  }

  return NULL;
}

/*===========================================================================*
 *			   lookup_slot_by_dev_nr			     *
 *===========================================================================*/
struct rproc* lookup_slot_by_dev_nr(dev_t dev_nr)
{
/* Lookup a service slot matching the given device number. */
  int slot_nr;
  struct rproc *rp;
  struct rprocpub *rpub;

  if(dev_nr <= 0) {
      return NULL;
  }

  for (slot_nr = 0; slot_nr < NR_SYS_PROCS; slot_nr++) {
      rp = &rproc[slot_nr];
      rpub = rp->r_pub;
      if (!(rp->r_flags & RS_IN_USE)) {
          continue;
      }
      if (rpub->dev_nr == dev_nr) {
          return rp;
      }
  }

  return NULL;
}

/*===========================================================================*
 *			   lookup_slot_by_domain			     *
 *===========================================================================*/
struct rproc* lookup_slot_by_domain(int domain)
{
/* Lookup a service slot matching the given protocol family. */
  int i, slot_nr;
  struct rproc *rp;
  struct rprocpub *rpub;

  if (domain <= 0) {
      return NULL;
  }

  for (slot_nr = 0; slot_nr < NR_SYS_PROCS; slot_nr++) {
      rp = &rproc[slot_nr];
      rpub = rp->r_pub;
      if (!(rp->r_flags & RS_IN_USE)) {
          continue;
      }
      for (i = 0; i < rpub->nr_domain; i++)
	  if (rpub->domain[i] == domain)
	      return rp;
  }

  return NULL;
}

/*===========================================================================*
 *			   lookup_slot_by_flags				     *
 *===========================================================================*/
struct rproc* lookup_slot_by_flags(int flags)
{
/* Lookup a service slot matching the given flags. */
  int slot_nr;
  struct rproc *rp;

  if(!flags) {
      return NULL;
  }

  for (slot_nr = 0; slot_nr < NR_SYS_PROCS; slot_nr++) {
      rp = &rproc[slot_nr];
      if (!(rp->r_flags & RS_IN_USE)) {
          continue;
      }
      if (rp->r_flags & flags) {
          return rp;
      }
  }

  return NULL;
}

/*===========================================================================*
 *				alloc_slot				     *
 *===========================================================================*/
int alloc_slot(rpp)
struct rproc **rpp;
{
/* Alloc a new system service slot. */
  int slot_nr;

  for (slot_nr = 0; slot_nr < NR_SYS_PROCS; slot_nr++) {
      *rpp = &rproc[slot_nr];			/* get pointer to slot */
      if (!((*rpp)->r_flags & RS_IN_USE)) 	/* check if available */
	  break;
  }
  if (slot_nr >= NR_SYS_PROCS) {
	return ENOMEM;
  }

  /* An acquired slot does not own an endpoint until creation succeeds. */
  (*rpp)->r_pid = -1;
  (*rpp)->r_pub->endpoint = NONE;
  (*rpp)->r_pub->in_use = FALSE;

  return OK;
}

/*===========================================================================*
 *				free_slot				     *
 *===========================================================================*/
void free_slot(rp)
struct rproc *rp;
{
/* Free a system service slot. */
  struct rprocpub *rpub;
  int slot;

  rpub = rp->r_pub;

  /* Send a late reply if there is any pending. */
  late_reply(rp, OK);

  /* Free memory if necessary. */
  if(rpub->sys_flags & SF_USE_COPY) {
      free_exec(rp);
  }

  /* Release only reciprocal instance links still owned by this slot.
   * This also covers a refusal before process creation, when the normal
   * deferred cleanup has not run. */
  if (rp->r_next_rp && rp->r_next_rp->r_prev_rp == rp)
      rp->r_next_rp->r_prev_rp = NULL;
  if (rp->r_prev_rp && rp->r_prev_rp->r_next_rp == rp)
      rp->r_prev_rp->r_next_rp = NULL;
  if (rp->r_new_rp && rp->r_new_rp->r_old_rp == rp)
      rp->r_new_rp->r_old_rp = NULL;
  if (rp->r_old_rp && rp->r_old_rp->r_new_rp == rp)
      rp->r_old_rp->r_new_rp = NULL;
  rp->r_next_rp = rp->r_prev_rp = NULL;
  rp->r_new_rp = rp->r_old_rp = NULL;

  /* Mark slot as no longer in use. */
  rp->r_flags = 0;
  rp->r_pid = -1;
  rpub->in_use = FALSE;
  /* Unpublished or already detached slots have no registry entry to clear.
   * In particular, failure before srv_fork must not alter another service. */
  if (rpub->endpoint != NONE &&
      rs_isokendpt(rpub->endpoint, &slot) == OK &&
      slot >= 0 && slot < NR_PROCS && rproc_ptr[slot] == rp)
      rproc_ptr[slot] = NULL;
  rpub->endpoint = NONE;
}


/*===========================================================================*
 *				get_next_name				     *
 *===========================================================================*/
static char *get_next_name(ptr, name, caller_label)
char *ptr;
char *name;
char *caller_label;
{
	/* Get the next name from the list of (IPC) program names.
	 */
	char *p, *q;
	size_t len;

	for (p= ptr; p[0] != '\0'; p= q)
	{
		/* Skip leading space */
		while (p[0] != '\0' && isspace((unsigned char)p[0]))
			p++;

		/* Find start of next word */
		q= p;
		while (q[0] != '\0' && !isspace((unsigned char)q[0]))
			q++;
		if (q == p)
			continue;
		len= q-p;
		if (len > RS_MAX_LABEL_LEN)
		{
			printf(
	"rs:get_next_name: bad ipc list entry '%.*s' for %s: too long\n",
				(int) len, p, caller_label);
			continue;
		}
		memcpy(name, p, len);
		name[len]= '\0';

		return q; /* found another */
	}

	return NULL; /* done */
}

/*===========================================================================*
 *				add_forward_ipc				     *
 *===========================================================================*/
void add_forward_ipc(rp, privp)
struct rproc *rp;
struct priv *privp;
{
	/* Add IPC send permissions to a process based on that process's IPC
	 * list.
	 */
	char name[RS_MAX_LABEL_LEN+1], *p;
	struct rproc *rrp;
	endpoint_t endpoint;
	int r;
	int priv_id;
	struct priv priv;
	struct rprocpub *rpub;

	rpub = rp->r_pub;
	p = rp->r_ipc_list;

	while ((p = get_next_name(p, name, rpub->label)) != NULL) {

		if (strcmp(name, "SYSTEM") == 0)
			endpoint= SYSTEM;
		else if (strcmp(name, "USER") == 0)
			endpoint= INIT_PROC_NR; /* all user procs */
		else
		{
			/* Set a privilege bit for every process matching the
			 * given process name. It is perfectly fine if this
			 * loop does not find any matches, as the target
			 * process(es) may not have been started yet. See
			 * add_backward_ipc() below.
			 */
			for (rrp=BEG_RPROC_ADDR; rrp<END_RPROC_ADDR; rrp++) {
				if (!(rrp->r_flags & RS_IN_USE))
					continue;

				if (!strcmp(rrp->r_pub->proc_name, name)) {
#if PRIV_DEBUG
					printf("  RS: add_forward_ipc: setting"
						" sendto bit for %d...\n",
						rrp->r_pub->endpoint);
#endif

					priv_id= rrp->r_priv.s_id;
					set_sys_bit(privp->s_ipc_to, priv_id);
				}
			}

			continue;
		}

		/* This code only applies to the exception cases. */
		if ((r = sys_getpriv(&priv, endpoint)) < 0)
		{
			printf(
		"add_forward_ipc: unable to get priv_id for '%s': %d\n",
				name, r);
			continue;
		}

#if PRIV_DEBUG
		printf("  RS: add_forward_ipc: setting sendto bit for %d...\n",
			endpoint);
#endif
		priv_id= priv.s_id;
		set_sys_bit(privp->s_ipc_to, priv_id);
	}
}


/*===========================================================================*
 *				add_backward_ipc			     *
 *===========================================================================*/
void add_backward_ipc(rp, privp)
struct rproc *rp;
struct priv *privp;
{
	/* Add IPC send permissions to a process based on other processes' IPC
	 * lists. This is enough to allow each such two processes to talk to
	 * each other, as the kernel guarantees send mask symmetry. We need to
	 * add these permissions now because the current process may not yet
	 * have existed at the time that the other process was initialized.
	 */
	char name[RS_MAX_LABEL_LEN+1], *p;
	struct rproc *rrp;
	struct rprocpub *rrpub;
	char *proc_name;
	int priv_id, is_ipc_all, is_ipc_all_sys;

	proc_name = rp->r_pub->proc_name;

	for (rrp=BEG_RPROC_ADDR; rrp<END_RPROC_ADDR; rrp++) {
		if (!(rrp->r_flags & RS_IN_USE))
			continue;

		if (!rrp->r_ipc_list[0])
			continue;

		/* If the process being checked is set to allow IPC to all
		 * other processes, or for all other system processes and the
		 * target process is a system process, add a permission bit.
		 */
		rrpub = rrp->r_pub;

		is_ipc_all = !strcmp(rrp->r_ipc_list, RSS_IPC_ALL);
		is_ipc_all_sys = !strcmp(rrp->r_ipc_list, RSS_IPC_ALL_SYS);

		if (is_ipc_all ||
			(is_ipc_all_sys && (privp->s_flags & SYS_PROC))) {
#if PRIV_DEBUG
			printf("  RS: add_backward_ipc: setting sendto bit "
				"for %d...\n", rrpub->endpoint);
#endif
			priv_id= rrp->r_priv.s_id;
			set_sys_bit(privp->s_ipc_to, priv_id);

			continue;
		}

		/* An IPC target list was provided for the process being
		 * checked here. Make sure that the name of the new process
		 * is in that process's list. There may be multiple matches.
		 */
		p = rrp->r_ipc_list;

		while ((p = get_next_name(p, name, rrpub->label)) != NULL) {
			if (!strcmp(proc_name, name)) {
#if PRIV_DEBUG
				printf("  RS: add_backward_ipc: setting sendto"
					" bit for %d...\n",
					rrpub->endpoint);
#endif
				priv_id= rrp->r_priv.s_id;
				set_sys_bit(privp->s_ipc_to, priv_id);
			}
		}
	}
}


/*===========================================================================*
 *				init_privs				     *
 *===========================================================================*/
void init_privs(rp, privp)
struct rproc *rp;
struct priv *privp;
{
	int i;
	int is_ipc_all, is_ipc_all_sys;

	/* Clear s_ipc_to */
	fill_send_mask(&privp->s_ipc_to, FALSE);

	is_ipc_all = !strcmp(rp->r_ipc_list, RSS_IPC_ALL);
	is_ipc_all_sys = !strcmp(rp->r_ipc_list, RSS_IPC_ALL_SYS);

#if PRIV_DEBUG
	printf("  RS: init_privs: ipc list is '%s'...\n", rp->r_ipc_list);
#endif

	if (!is_ipc_all && !is_ipc_all_sys)
	{
		add_forward_ipc(rp, privp);
		add_backward_ipc(rp, privp);

	}
	else
	{
		for (i= 0; i<NR_SYS_PROCS; i++)
		{
			if (is_ipc_all || i != USER_PRIV_ID)
				set_sys_bit(privp->s_ipc_to, i);
		}
	}
}

