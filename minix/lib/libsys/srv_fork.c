#include "syslib.h"

#include <string.h>

pid_t
srv_fork_endpoint(uid_t reuid, gid_t regid, endpoint_t *child_ep)
{
	message m;
	pid_t pid;

	memset(&m, 0, sizeof(m));
	m.m_lsys_pm_srv_fork.uid = reuid;
	m.m_lsys_pm_srv_fork.gid = regid;
	pid = _taskcall(PM_PROC_NR, PM_SRV_FORK, &m);
	if (pid >= 0 && child_ep != NULL)
		*child_ep = m.m_pm_lsys_srv_fork.endpt;
	return pid;
}

pid_t
srv_fork(uid_t reuid, gid_t regid)
{
	return srv_fork_endpoint(reuid, regid, NULL);
}
