# Portable developer-only report; not installed in MINIX.
.POSIX:
CC = cc
CFLAGS = -O2 -Wall -Wextra -Werror
CORE = ../../minix/drivers/video/gma945_metadata
all: gma945-report
gma945-report: report.c $(CORE)/gma945_metadata.c $(CORE)/gma945_metadata.h
	$(CC) $(CPPFLAGS) $(CFLAGS) -std=c99 -I$(CORE) report.c $(CORE)/gma945_metadata.c $(LDFLAGS) -o $@
check: gma945-report
	sh check.sh ./gma945-report
clean:
	rm -f gma945-report
