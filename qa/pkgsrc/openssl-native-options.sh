#!/bin/sh
# Measure optional APIs for a restricted static SDK. No failure of a working
# runtime is reinterpreted as feature absence. Never change OS RNG seeding.
set -eu
[ "$#" -eq 1 ] || exit 2
out=$1
[ ! -e "$out" ] && [ ! -L "$out" ] || exit 1
work=$(mktemp -d ./openssl-api.XXXXXX)
trap 'rm -rf "$work"' 0
trap 'exit 1' 1 2 15
options=''
probe() {
    name=$1; disable=$2; shift 2
    cat > "$work/$name.c"
    if cc -std=c99 -D_POSIX_C_SOURCE=200809L -D_NETBSD_SOURCE=1 -Werror=implicit-function-declaration "$work/$name.c" "$@" -o "$work/$name"; then
        "$work/$name" || return 1
        printf 'OPENSSL_OPTIONAL_API_AVAILABLE %s\n' "$name" >&2
    else
        printf 'OPENSSL_OPTIONAL_API_COMPILE_LINK_UNAVAILABLE %s (%s)\n' "$name" "$disable" >&2
        options="$options $disable"
    fi
}
probe pthread no-threads -pthread <<'C'
#include <pthread.h>
static void *worker(void *p) {return p;}
int main(void) { pthread_t t; void *r=0; int v=1; return pthread_create(&t,0,worker,&v) || pthread_join(t,&r) || r!=&v; }
C
probe dso no-dso <<'C'
#include <dlfcn.h>
int main(void) {void *p=dlopen(0,RTLD_NOW); return !p || dlclose(p);}
C
# Upstream async uses context switching; an ordinary context restore tests
# both declaration/link and actual behavior, rather than a header alone.
probe async no-async <<'C'
#include <ucontext.h>
static volatile int entered;
int main(void) {ucontext_t c; if(getcontext(&c)) return 1; if(!entered){entered=1; if(setcontext(&c)) return 1; return 2;} return 0;}
C
printf '%s\n' "$options" > "$out"
