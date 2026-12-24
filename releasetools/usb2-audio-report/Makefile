# Portable developer tool; not included in the installed command set.
.POSIX:
CC = cc
CFLAGS = -O2 -Wall -Wextra -Werror
CORE = ../../minix/drivers/usb/usb2hcd

all: usb2-audio-report

usb2-audio-report: report.c $(CORE)/configuration_descriptor.c $(CORE)/usb2.h
	$(CC) $(CPPFLAGS) $(CFLAGS) -std=c99 -I$(CORE) report.c $(CORE)/configuration_descriptor.c $(LDFLAGS) -o $@

check: usb2-audio-report
	sh check.sh ./usb2-audio-report

clean:
	rm -f usb2-audio-report
