# Portable developer tool; not installed with MINIX.
.POSIX:
CC = cc
CFLAGS = -O2 -Wall -Wextra -Werror -pedantic
CORE = ../../minix/drivers/power/acpi

all: acpi-battery-report

acpi-battery-report: report.c $(CORE)/battery_metadata.c $(CORE)/battery_metadata.h
	$(CC) $(CPPFLAGS) $(CFLAGS) -std=c99 -I$(CORE) report.c $(CORE)/battery_metadata.c $(LDFLAGS) -o $@

check: acpi-battery-report
	sh check.sh ./acpi-battery-report

clean:
	rm -f acpi-battery-report
