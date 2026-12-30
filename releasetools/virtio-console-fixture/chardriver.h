#ifndef CONSOLE_FIXTURE_CHARDRIVER_H
#define CONSOLE_FIXTURE_CHARDRIVER_H
#include "virtio-rng-fixture/host.h"
#include <time.h>
#define CDEV_NONBLOCK 1
#define CDEV_OP_RD 1
#define CDEV_OP_WR 2
#define CDEV_OP_ERR 4
#define CDEV_NOTIFY 8
#define EDONTREPLY (-998)
#define MIN(a,b) ((a)<(b)?(a):(b))
typedef unsigned devminor_t;
typedef unsigned cdev_id_t;
typedef uint64_t u64_t;
struct chardriver {
	int (*cdr_open)(devminor_t,int,endpoint_t);
	ssize_t (*cdr_read)(devminor_t,u64_t,endpoint_t,cp_grant_id_t,size_t,int,cdev_id_t);
	ssize_t (*cdr_write)(devminor_t,u64_t,endpoint_t,cp_grant_id_t,size_t,int,cdev_id_t);
	int (*cdr_cancel)(devminor_t,endpoint_t,cdev_id_t);
	int (*cdr_select)(devminor_t,unsigned,endpoint_t);
	void (*cdr_intr)(unsigned);
	void (*cdr_alarm)(clock_t);
};
void chardriver_announce(void);
void chardriver_terminate(void);
void chardriver_task(const struct chardriver *);
void chardriver_reply_task(endpoint_t,cdev_id_t,int);
void chardriver_reply_select(endpoint_t,devminor_t,int);
int sys_safecopyto(endpoint_t,cp_grant_id_t,size_t,vir_bytes,size_t);
#endif
