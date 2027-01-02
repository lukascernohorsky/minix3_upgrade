#!/bin/sh
# An actual installed GNU make consumer, using only private local fixtures,
# the native C compiler and ordinary sequential/parallel build operations.
set -eu
[ "$#" -eq 1 ] || exit 2
prefix=$1
case "$prefix" in /*) :;; *) exit 2;; esac
gmake="$prefix/bin/gmake"
[ -x "$gmake" ] && [ ! -g "$gmake" ] && [ ! -u "$gmake" ] || exit 1
[ "$("$gmake" --version | sed -n '1p')" = 'GNU Make 4.4.1' ]
work=$(mktemp -d "$(pwd)/gmake-smoke.XXXXXX")
trap 'rm -rf "$work"' 0
trap 'exit 1' 1 2 15
cd "$work"
mkdir subdir
cat > config.mk <<'MK'
CPPFLAGS = -DQA_OFFSET=2
MK
cat > config.h <<'C'
#define QA_VALUE 40
C
cat > main.c <<'C'
#include <stdio.h>
int qa_value(void);
int main(void) { printf("%d\n", qa_value()); return 0; }
C
cat > value.c <<'C'
#include "config.h"
int qa_value(void) { return QA_VALUE + QA_OFFSET; }
C
cat > Makefile <<'MK'
include config.mk
SOURCES := $(wildcard *.c)
OBJECTS := $(patsubst %.c,build/%.o,$(SOURCES))
ifeq ($(findstring jobserver,$(.FEATURES)),)
$(error GNU make recursive jobserver unavailable)
endif
ifneq ($(shell printf gmake),gmake)
$(error GNU make shell function failed)
endif
.PHONY: all fail
all: app subdir/.done
app: $(OBJECTS)
	$(CC) $(OBJECTS) -o $@
build/%.o: %.c config.h | build
	$(CC) $(CPPFLAGS) -c $< -o $@
build:
	mkdir build
subdir/.done:
	$(MAKE) -C subdir all
fail:
	false
	printf unexpected > failure-marker
MK
cat > subdir/Makefile <<'MK'
.PHONY: all
all:
	printf '%s\n' recursive-ok > .done
MK
# Ordinary parallel and recursive make, include/config substitution, GNU
# pattern and order-only prerequisites, actual C object compilation and link.
"$gmake" -j2 all
[ "$(./app)" = 42 ]
[ "$(cat subdir/.done)" = recursive-ok ]
"$gmake" -q app
sleep 1
touch build
"$gmake" -q app
# A real header change schedules a rebuild and changes the compiled result.
sleep 1
printf '%s\n' '#define QA_VALUE 41' > config.h
if "$gmake" -q app; then
    echo 'gmake incorrectly reports changed dependency up to date' >&2
    exit 1
else
    [ "$?" -eq 1 ]
fi
"$gmake" -j2 app
[ "$(./app)" = 43 ]
"$gmake" -q app
# A failed recipe must never execute its following ordinary recipe line.
if "$gmake" fail; then
    echo 'gmake incorrectly accepted failed recipe' >&2
    exit 1
fi
[ ! -e failure-marker ]
printf '%s\n' 'GMAKE_CORE_BUILD_OK 4.4.1 parallel/recursive/pattern/order-only/rebuild/failure'
