#!/bin/sh
# Actual shell classifier, controlled local command outcomes only.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
awk '/^gzip_step\(\)/ {p=1;n++} /^reason=GZIP_COMPRESS$/ {p=0;exit} p {print} END{if(n!=1)exit 1}' "$root/releasetools/amd64_transfer/archiveqa.sh" | sed 's@/archiveqa/gzip@gzip_fixture@' > "$work/fragment"
cat > "$work/harness" <<'END'
#!/bin/sh
set -eu
mode=$1
. "$2"
gzip_fixture(){
    case $mode in
        success) return 0;;
        exec) return 126;;
        signal) return 139;;
        memory) printf '%s\n' 'gzip: malloc failed' >&2;;
        init) printf '%s\n' 'gzip: deflateInit2 failed' >&2;;
        codec) printf '%s\n' 'gzip: deflate failed' >&2;;
        stat) printf '%s\n' 'gzip: could not stat input: fixture' >&2;;
        open) printf '%s\n' "gzip: can't open fixture" >&2;;
        data) printf '%s\n' 'gzip: truncated input' >&2;;
        write) printf '%s\n' 'gzip: write: No space left on device' >&2;;
        read) printf '%s\n' 'gzip: read: Input/output error' >&2;;
        format) printf '%s\n' 'gzip: snprintf' >&2;;
        *) printf '%s\n' 'private unclassified diagnostic' >&2;;
    esac
    return 2
}
if gzip_step "$3" -c fixture; then printf '0:%s\n' "$reason"; else printf '1:%s\n' "$reason"; fi
END
for spec in success:COMPRESS:0:GZIP_COMPRESS unknown:COMPRESS:1:GZIP_COMPRESS unknown:TEST:1:GZIP_TEST unknown:DECODE:1:GZIP_DECODE exec:COMPRESS:1:GZIP_EXEC signal:TEST:1:GZIP_SIGNAL_EXIT memory:COMPRESS:1:GZIP_MEMORY init:DECODE:1:GZIP_INIT codec:COMPRESS:1:GZIP_CODEC stat:COMPRESS:1:GZIP_STAT open:TEST:1:GZIP_OPEN data:DECODE:1:GZIP_DATA write:COMPRESS:1:GZIP_WRITE read:TEST:1:GZIP_READ format:COMPRESS:1:GZIP_FORMAT; do
    IFS=: read -r mode stage status expected <<EOF
$spec
EOF
    result=$(cd "$work" && sh harness "$mode" ./fragment "$stage")
    test "$result" = "$status:$expected"
    grep -F "\"ARCHIVEQA_CAUSE_$expected\"" "$root/releasetools/amd64_transfer/login_reexec_probe.c" >/dev/null
done
echo 'PASS: actual gzip operation classifier, 14 fixed failure cases and successful continuation'
