
#include <minix/paths.h>

#include <sys/ioctl.h>
#include <stdio.h>
#include <fcntl.h>
#include <stdint.h>
#include <inttypes.h>
#include <unistd.h>

/* MIOCRAMSIZE transfers exactly a uint32_t byte count on either ABI. */
#define KFACTOR UINT32_C(1024)

static int
parse_size(const char *text, uint32_t *bytes)
{
	uint32_t n = 0, digit;
	const uint32_t max = UINT32_MAX / KFACTOR;

	if (*text == '\0')
		return -1;
	for (; *text; text++) {
		if (*text < '0' || *text > '9')
			return -1;
		digit = (uint32_t)(*text - '0');
		if (n > (max - digit) / 10)
			return -1;
		n = n * 10 + digit;
	}
	*bytes = n * KFACTOR;
	return 0;
}

int
main(int argc, char *argv[])
{
	int fd;
	uint32_t size;
	const char *d;

	if (argc < 2 || argc > 3) {
		fprintf(stderr, "usage: %s <size in kB> [device]\n",
		    argv[0]);
		return 1;
	}
	if (parse_size(argv[1], &size) != 0) {
		fprintf(stderr, "size must be a non-negative decimal kB count within the 32-bit device limit.\n");
		return 1;
	}

	d = argc == 2 ? _PATH_RAMDISK : argv[2];
	if ((fd = open(d, O_RDONLY)) < 0) {
		perror(d);
		return 1;
	}
	if (ioctl(fd, MIOCRAMSIZE, &size) < 0) {
		perror("MIOCRAMSIZE");
		(void)close(fd);
		return 1;
	}
	if (close(fd) < 0) {
		perror(d);
		return 1;
	}
	fprintf(stdout, "size on %s set to %" PRIu32 "kB\n", d, size / KFACTOR);
	return 0;
}
