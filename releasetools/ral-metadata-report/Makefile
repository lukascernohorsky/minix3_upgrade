# Portable developer-only report; not installed in MINIX.
.POSIX:
CC = cc
CFLAGS = -O2 -Wall -Wextra -Werror
CORE = ../../minix/drivers/net/ral_metadata
all: ral-metadata-report
ral-metadata-report: report.c $(CORE)/ral_metadata.c $(CORE)/ral_metadata.h
	$(CC) $(CPPFLAGS) $(CFLAGS) -std=c99 -I$(CORE) report.c $(CORE)/ral_metadata.c $(LDFLAGS) -o $@
check: ral-metadata-report
	sh check.sh ./ral-metadata-report
clean:
	rm -f ral-metadata-report
