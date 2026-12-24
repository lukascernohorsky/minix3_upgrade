# Portable developer tool; not installed with MINIX.
.POSIX:
CC = cc
CFLAGS = -O2 -Wall -Wextra -Werror -pedantic -Wformat=2
CORE = ../../minix/drivers/hid/pckbd

all: elantech-report

elantech-report: report.c $(CORE)/elantech_legacy.c $(CORE)/elantech_legacy.h
	$(CC) $(CPPFLAGS) $(CFLAGS) -std=c99 -I$(CORE) report.c $(CORE)/elantech_legacy.c $(LDFLAGS) -o $@

check: elantech-report
	sh check.sh ./elantech-report

clean:
	rm -f elantech-report
