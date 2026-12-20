/* Disposable non-core service. No production build or IPC crash command. */
#include <minix/drivers.h>
#include <minix/sef.h>
#include <stdio.h>

static int init_type;

static int
probe_init(int type, sef_init_info_t *info)
{
	(void)info;
	init_type = type;
	return OK;
}

int
main(void)
{
	message m;

	sef_setcb_init_fresh(probe_init);
	sef_setcb_init_restart(probe_init);
	sef_startup();

	/* Exit only after the SEF initialization reply has been sent. */
	if (init_type == SEF_INIT_FRESH) {
		printf("MINIX_RSPROBE fresh ep=%d\n", (int)sef_self());
		fflush(stdout);
		sef_exit(1);
	}
	if (init_type == SEF_INIT_RESTART) {
		printf("MINIX_RSPROBE restarted ep=%d\n", (int)sef_self());
		fflush(stdout);
	}
	for (;;)
		(void)sef_receive(ANY, &m);
}
