/* Test the actual relay with the host's PTY discipline, no fake tty. */
#define main vconsole_tty_main
#include "../minix/commands/vconsole-tty/vconsole_tty.c"
#undef main
#include <sys/socket.h>
#include <sys/wait.h>
#include <assert.h>
#include <string.h>

static void
exact(int fd, const char *expected)
{
	size_t done = 0, len = strlen(expected);
	char received[128];
	assert(len<=sizeof(received));
	while(done<len) {
		fd_set r;
		struct timeval t={3,0};
		FD_ZERO(&r); FD_SET(fd,&r);
		assert(select(fd+1,&r,NULL,NULL,&t)==1);
		ssize_t n=read(fd,received+done,len-done);
		assert(n>0); done+=(size_t)n;
	}
	assert(!memcmp(received,expected,len));
}

int main(void)
{
	int pair[2], master, slave, status;
	struct termios ts;
	pid_t child;

	assert(socketpair(AF_UNIX,SOCK_STREAM,0,pair)==0);
	assert(openpty(&master,&slave,NULL,NULL,NULL)==0);
	assert(tcgetattr(slave,&ts)==0);
	ts.c_lflag |= ICANON;
	ts.c_lflag &= ~ECHO;
	ts.c_oflag &= ~OPOST;
	assert(tcsetattr(slave,TCSANOW,&ts)==0);
	child=fork(); assert(child>=0);
	if(child==0) {
		close(pair[0]);
		close(slave);
		struct sigaction sa={0}; sa.sa_handler=on_signal;
		sigemptyset(&sa.sa_mask); assert(sigaction(SIGTERM,&sa,NULL)==0);
		_exit(relay(pair[1],master)==0?0:1);
	}
	close(pair[1]); close(master);
	/* A canonical line is not delivered without a newline. */
	assert(write(pair[0],"hello",5)==5);
	fd_set r; struct timeval t={0,100000}; FD_ZERO(&r); FD_SET(slave,&r);
	assert(select(slave+1,&r,NULL,NULL,&t)==0);
	assert(write(pair[0],"\n",1)==1);
	exact(slave,"hello\n");
	assert(write(slave,"reply\n",6)==6);
	exact(pair[0],"reply\n");
	assert(kill(child,SIGTERM)==0);
	assert(waitpid(child,&status,0)==child && WIFEXITED(status) && WEXITSTATUS(status)==0);
	close(slave);close(pair[0]);
	puts("PASS: real host PTY canonical input and bidirectional relay; clean signal shutdown");
	return 0;
}
