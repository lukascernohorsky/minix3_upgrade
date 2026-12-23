# Portable developer tool; not included in the installed MINIX command set.
.POSIX:
CC = cc
CFLAGS = -O2 -Wall -Wextra -Werror
CORE = ../../minix/drivers/audio/hdaudio_metadata

all: hda-metadata-report

hda-metadata-report: report.c $(CORE)/hda_metadata.c $(CORE)/hda_metadata.h
	$(CC) $(CPPFLAGS) $(CFLAGS) -std=c99 -I$(CORE) report.c $(CORE)/hda_metadata.c $(LDFLAGS) -o $@

check: hda-metadata-report
	sh check.sh ./hda-metadata-report

clean:
	rm -f hda-metadata-report
