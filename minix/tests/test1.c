/* test 1 */

#include <sys/types.h>
#include <sys/wait.h>
#include <errno.h>
#include <signal.h>
#include <stdlib.h>
#include <unistd.h>
#include <stdio.h>

#define SIGNUM SIGUSR1
int max_error = 4;
#include "common.h"

#define ITERATIONS 10

volatile sig_atomic_t glov, gct;
int subtest;

int main(int argc, char *argv []);
void test1a(void);
void parent(pid_t childpid, int expected);
void child(int i);
void test1b(void);
void parent1(pid_t childpid);
void func(int s);
void child1(void);

int main(argc, argv)
int argc;
char *argv[];
{
  int i, m = 0xFFFF;

  start(1);

  if (argc == 2) m = atoi(argv[1]);

  for (i = 0; i < ITERATIONS; i++) {
	if (m & 00001) test1a();
	if (m & 00002) test1b();
  }

  quit();
  return(-1);			/* impossible */
}

void test1a()
{
  int i, n;
  pid_t pid;

  subtest = 1;
  n = 4;
  for (i = 0; i < n; i++) {
	if ((pid = fork())) {
		if (pid < 0) {
			printf("\nTest 1 fork failed\n");
			exit(1);
		}
		parent(pid, 100+i);
	} else
		child(i);
  }
}

void parent(pid_t childpid, int expected)
{
  int status;
  pid_t r;

  do {
	r = waitpid(childpid, &status, 0);
  } while (r < 0 && errno == EINTR);
  if (r != childpid) {
	perror("Test 1 waitpid");
	exit(1);
  }
  if (!WIFEXITED(status) || WEXITSTATUS(status) != expected) {
	fprintf(stderr, "Test 1 child status %#x, expected exit %d\n",
	    status, expected);
	exit(1);
  }
}

void child(i)
int i;
{
  (void) getpid();
  exit(100+i);
}

void test1b()
{
  int i;
  pid_t k;

  subtest = 2;
  for (i = 0; i < 4; i++) {
	glov = gct = 0;
	if (signal(SIGNUM, func) == SIG_ERR) {
		perror("Test 1 signal");
		exit(1);
	}
	if ((k = fork())) {
		if (k < 0) {
			printf("Test 1 fork failed\n");
			exit(1);
		}
		parent1(k);
	} else
		child1();
  }
}

void parent1(pid_t childpid)
{
  int r;

  do {
	r = kill(childpid, SIGNUM);
  } while (r < 0 && errno == EINTR);
  if (r < 0) {
	perror("Test 1 kill");
	exit(1);
  }
  parent(childpid, 1);
}

void func(s)
int s;				/* for ANSI */
{
  glov++;
  gct++;
}

void child1()
{
  sigset_t blocked, waiting;

  /* Keep the immediate post-fork delivery test. SIGUSR1 may already
   * have run. Block it while checking glov, then atomically unblock
   * and sleep so a signal between the check and sleep cannot be lost. */
  if (sigemptyset(&blocked) < 0 || sigaddset(&blocked, SIGNUM) < 0 ||
      sigprocmask(SIG_BLOCK, &blocked, &waiting) < 0 ||
      sigdelset(&waiting, SIGNUM) < 0 || sigdelset(&waiting, SIGALRM) < 0 ||
      signal(SIGALRM, SIG_DFL) == SIG_ERR) {
	perror("Test 1 signal mask");
	_exit(2);
  }

  /* Let parent() report a signaled child instead of spinning forever. */
  alarm(15);
  while (glov == 0) {
	if (sigsuspend(&waiting) != -1 || errno != EINTR) {
		perror("Test 1 sigsuspend");
		_exit(2);
	}
  }
  alarm(0);
  _exit(gct);
}

