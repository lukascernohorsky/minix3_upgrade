# Report only bounded text already captured for this disposable QEMU run.
# No monitor commands, new access routes or guest/system state changes.
amd64_service_serial_diagnostics()
{
    [ "$#" -eq 1 ] || return 2
    for channel in tty1 tty2; do
        logfile="$1.$channel.log"
        printf '\nGuest service serial %s (last 8192 bytes, printable text):\n' "$channel"
        if [ -f "$logfile" ] && [ ! -L "$logfile" ] && [ -s "$logfile" ]; then
            # Retain message text and ordinary line endings; omit terminal
            # control bytes. Never read a linked or unexpected file.
            LC_ALL=C tail -c 8192 "$logfile" |
                LC_ALL=C tr -cd '\011\012\015\040-\176'
            printf '\n'
        else
            printf '(no captured output)\n'
        fi
    done
}
