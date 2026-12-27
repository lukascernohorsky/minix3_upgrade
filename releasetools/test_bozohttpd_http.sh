#!/bin/sh
# Ordinary inetd-mode traffic on inherited files; never bind a listener.
# Also run on MINIX with its installed binary, not a host substitute.
set -eu
server=${1:-/usr/libexec/bozohttpd}
test -x "$server"
work=$(mktemp -d "${TMPDIR:-/tmp}/bozohttpd-smoke.XXXXXXXX")
trap 'rm -rf "$work"' EXIT HUP INT TERM
umask 077
mkdir "$work/www"
printf '%s\n' 'MINIX HTTP static fixture' > "$work/www/fixture.txt"
size=$(wc -c < "$work/www/fixture.txt" | tr -d '[:space:]')
for method in GET HEAD; do
    printf '%s /fixture.txt HTTP/1.0\r\nHost: localhost\r\n\r\n' "$method" > "$work/request"
    "$server" -n -q "$work/www" localhost < "$work/request" > "$work/response"
    # Inspect the complete response, including the header/body separator.
    # Check status and exact single content-length/type before body extraction.
    awk -v size="$size" '
        { sub(/\r$/, "") }
        NR == 1 { if ($0 != "HTTP/1.0 200 OK") exit 1; next }
        /^$/ { print NR; done=1; exit }
        tolower($0) ~ /^content-length:/ {
            if (++lengths != 1 || $0 != "Content-Length: " size) exit 1
        }
        tolower($0) ~ /^content-type:/ {
            if (++types != 1 || $0 != "Content-Type: text/plain") exit 1
        }
        END { if (!done || lengths != 1 || types != 1) exit 1 }
    ' "$work/response" > "$work/offset"
    offset=$(cat "$work/offset")
    tail -n "+$((offset + 1))" "$work/response" > "$work/body"
    if [ "$method" = GET ]; then
        cmp "$work/www/fixture.txt" "$work/body"
    else
        test ! -s "$work/body"
    fi
    printf 'HTTP %s: exact status, Content-Length, Content-Type and body semantics\n' "$method"
done
printf '%s\n' MINIX_BOZOHTTPD_HTTP_OK
