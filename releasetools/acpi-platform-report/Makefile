# Portable developer tool; not installed with MINIX.
.POSIX:
CC = cc
CFLAGS = -O2 -Wall -Wextra -Werror -pedantic
CORE = ../../minix/drivers/power/acpi
SOURCES = $(CORE)/power_status_metadata.c $(CORE)/thermal_metadata.c
HEADERS = $(CORE)/power_status_metadata.h $(CORE)/thermal_metadata.h

all: acpi-platform-report

acpi-platform-report: report.c $(SOURCES) $(HEADERS)
	$(CC) $(CPPFLAGS) $(CFLAGS) -std=c99 -I$(CORE) report.c $(SOURCES) $(LDFLAGS) -o $@

check: acpi-platform-report
	sh check.sh ./acpi-platform-report

clean:
	rm -f acpi-platform-report
