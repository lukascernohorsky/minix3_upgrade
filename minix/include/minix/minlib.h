#ifndef _MINLIB
#define _MINLIB

#include <sys/mount.h>
#include <minix/cpu_helpers.h>

/* Miscellaneous BSD. */
char *itoa(int _n);

/* Miscellaneous MINIX. */
void std_err(const char *_s);
void prints(const char *_s, ...);
int fsversion(char *_dev, char *_prog);
int load_mtab(char *_prog_name);
int get_mtab_entry(char dev[PATH_MAX], char mount_point[PATH_MAX],
			char type[MNTNAMELEN], char flags[MNTFLAGLEN]);
int servxcheck(unsigned long peer, const char *service,
	void (*logf)(int pass, const char *name));
const char *servxfile(const char *file);

/* return values for fsversion */
#define FSVERSION_MFS1		0x00001
#define FSVERSION_MFS2		0x00002
#define FSVERSION_MFS3		0x00003
#define FSVERSION_EXT2		0x10002
#define FSVERSION_ISO9660	0x20001

#endif
