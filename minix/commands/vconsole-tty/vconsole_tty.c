/* Attach an optional raw VirtIO console to the existing PTY/TTY
 * discipline. MINIX BSD license. Never spawn a shell or login itself.
 */
#include <sys/types.h>
#include <sys/select.h>
#include <fcntl.h>
#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include <termios.h>
#ifdef __linux__
#include <pty.h>
#else
#include <util.h>
#endif

#define BUFSIZE 4096

struct stream {
	unsigned char data[BUFSIZE];
	size_t first, end;
};

static volatile sig_atomic_t stopping;

static void
on_signal(int UNUSED_signo)
{
	(void)UNUSED_signo;
	stopping = 1;
}

static int
nonblock(int fd)
{
	int flags = fcntl(fd, F_GETFL);
	return flags < 0 ? -1 : fcntl(fd, F_SETFL, flags | O_NONBLOCK);
}

static int
transient(void)
{
	return errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK;
}

static int
stream_read(int fd, struct stream *s)
{
	ssize_t n;

	/* No overwrite while an earlier prefix is waiting for delivery. */
	n = read(fd, s->data, sizeof(s->data));
	if (n < 0)
		return transient() ? 0 : -1;
	if (n == 0) {
		errno = EIO;
		return -1;
	}
	s->first = 0;
	s->end = (size_t)n;
	return 0;
}

static int
stream_write(int fd, struct stream *s)
{
	ssize_t n;

	n = write(fd, s->data + s->first, s->end - s->first);
	if (n < 0)
		return transient() ? 0 : -1;
	if (n == 0) {
		errno = EIO;
		return -1;
	}
	s->first += (size_t)n;
	if (s->first == s->end)
		s->first = s->end = 0;
	return 0;
}

static int
relay(int raw, int master)
{
	struct stream to_pty = {{0}, 0, 0}, to_raw = {{0}, 0, 0};
	fd_set rd, wr, err;
	int highest = raw > master ? raw : master;

	if (raw < 0 || master < 0 || highest >= FD_SETSIZE) {
		errno = EINVAL;
		return -1;
	}
	if (nonblock(raw) < 0 || nonblock(master) < 0)
		return -1;
	while (!stopping) {
		struct timeval timeout = {1, 0};
		FD_ZERO(&rd);
		FD_ZERO(&wr);
		FD_ZERO(&err);
		FD_SET(raw, &err);
		FD_SET(master, &err);
		if (!to_pty.end)
			FD_SET(raw, &rd);
		else
			FD_SET(master, &wr);
		if (!to_raw.end)
			FD_SET(master, &rd);
		else
			FD_SET(raw, &wr);
		if (select(highest + 1, &rd, &wr, &err, &timeout) < 0) {
			if (errno == EINTR)
				continue;
			return -1;
		}
		if (stopping)
			break;
		if (FD_ISSET(raw, &err) || FD_ISSET(master, &err)) {
			errno = EIO;
			return -1;
		}
		if ((FD_ISSET(raw, &rd) && stream_read(raw, &to_pty) < 0) ||
		    (FD_ISSET(master, &rd) && stream_read(master, &to_raw) < 0) ||
		    (FD_ISSET(master, &wr) && stream_write(master, &to_pty) < 0) ||
		    (FD_ISSET(raw, &wr) && stream_write(raw, &to_raw) < 0))
			return -1;
	}
	return 0;
}

int
main(int argc, char **argv)
{
	int raw, master, slave, result;
	const char *name;
	struct sigaction sa = {0};

	if (argc != 2) {
		fprintf(stderr, "usage: %s /dev/vconsole\n", argv[0]);
		return EXIT_FAILURE;
	}
	raw = open(argv[1], O_RDWR | O_NOCTTY | O_NONBLOCK);
	if (raw < 0) {
		perror(argv[1]);
		return EXIT_FAILURE;
	}
	if (openpty(&master, &slave, NULL, NULL, NULL) < 0) {
		perror("openpty");
		close(raw);
		return EXIT_FAILURE;
	}
	/* Keep the slave open while the operator connects an application.
	 * The PTY service implements canonical input, echo and termios. */
	name = ttyname(slave);
	if (name == NULL) {
		perror("ttyname");
		result = -1;
	} else {
		sa.sa_handler = on_signal;
		sigemptyset(&sa.sa_mask);
		if (sigaction(SIGTERM, &sa, NULL) < 0 ||
		    sigaction(SIGINT, &sa, NULL) < 0) {
			perror("sigaction");
			result = -1;
		} else {
			printf("%s\n", name);
			fflush(stdout);
			result = relay(raw, master);
			if (result < 0)
				perror("vconsole-tty");
		}
	}
	close(master);
	close(slave);
	close(raw);
	return result == 0 ? EXIT_SUCCESS : EXIT_FAILURE;
}
