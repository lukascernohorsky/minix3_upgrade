#!/bin/sh
# Build actual NetBSD-imported bozohttpd using its portable Makefile.boot.
# Host TLS uses OpenSSL; installed MINIX binary is checked separately.
set -eu
cd "$(dirname "$0")/.."
root=$PWD
work=$(mktemp -d "${TMPDIR:-/tmp}/bozohttpd-host.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
umask 077
mkdir "$work/src" "$work/www"
cp libexec/httpd/Makefile.boot libexec/httpd/*.c libexec/httpd/*.h "$work/src/"
(cd "$work/src" && make -f Makefile.boot CC="${CC:-cc}" CPPFLAGS=-DDO_HTPASSWD EXTRALIBS=-lcrypt)
sh "$root/releasetools/test_bozohttpd_http.sh" "$work/src/bozohttpd"
# Benign false-success controls: a mock emits wrong ordinary responses or
# an unsuccessful process status; no real service or network is involved.
cat > "$work/mock" <<'MOCK'
#!/bin/sh
read -r request
status='200 OK'; size=26; type=text/plain
case "$BOZO_TEST_FAULT" in
    status) status='404 Not Found' ;;
    length) size=27 ;;
    type) type=text/html ;;
esac
printf 'HTTP/1.0 %s\r\nContent-Length: %s\r\nContent-Type: %s\r\n' "$status" "$size" "$type"
if [ "$BOZO_TEST_FAULT" = duplicate ]; then printf 'Content-Length: 26\r\n'; fi
printf '\r\n'
case "$request" in
    GET*) if [ "$BOZO_TEST_FAULT" != missing ]; then printf '%s\n' 'MINIX HTTP static fixture'; fi ;;
    HEAD*) if [ "$BOZO_TEST_FAULT" = headbody ]; then printf '%s\n' 'MINIX HTTP static fixture'; fi ;;
esac
if [ "$BOZO_TEST_FAULT" = exit ]; then exit 7; fi
exit 0
MOCK
chmod 700 "$work/mock"
# First prove that the control itself is capable of passing.
BOZO_TEST_FAULT=none sh "$root/releasetools/test_bozohttpd_http.sh" "$work/mock" > "$work/control.log"
for fault in status length type duplicate missing headbody exit; do
    if BOZO_TEST_FAULT=$fault sh "$root/releasetools/test_bozohttpd_http.sh" "$work/mock" > "$work/fault.log" 2>&1; then
        echo "HTTP fixture incorrectly accepted $fault" >&2; exit 1
    fi
done
echo 'HTTP fixture: seven benign false-success controls rejected'
printf '%s\n' 'MINIX HTTPS static fixture' > "$work/www/fixture.txt"
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=localhost \
    -addext subjectAltName=DNS:localhost -keyout "$work/key.pem" -out "$work/cert.pem" > "$work/cert.log" 2>&1 || { cat "$work/cert.log" >&2; exit 1; }
${CC:-cc} -std=c99 -O2 -Wall -Wextra -Werror "$root/releasetools/test_bozohttpd_tls.c" \
    -lssl -lcrypto -o "$work/tls-client"
timeout 40 "$work/tls-client" "$work/src/bozohttpd" "$work/www" "$work/cert.pem" "$work/key.pem"
echo 'bozohttpd host HTTP/TLS functional smoke passed (Lua disabled in Makefile.boot)'
