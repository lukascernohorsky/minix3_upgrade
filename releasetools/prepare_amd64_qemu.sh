#!/bin/sh
# Ubuntu hosted runner prerequisites; retain the runner's signed APT sources.
set -eu
firmware=${1:-/usr/share/OVMF}
[ "$#" -le 1 ] || exit 2

ready()
{
    for pkg in qemu-system-x86 ovmf; do
        status=$(dpkg-query -W -f='${db:Status-Status}' "$pkg" 2>/dev/null) ||
            return 1
        [ "$status" = installed ] || return 1
    done
    command -v qemu-system-x86_64 >/dev/null 2>&1 &&
        qemu-system-x86_64 --version >/dev/null &&
        test -s "$firmware/OVMF_CODE_4M.fd" &&
        test -s "$firmware/OVMF_VARS_4M.fd"
}

if ready; then
    echo 'Using verified installed QEMU/OVMF runner packages.'
else
    echo 'Preparing QEMU/OVMF: refresh signed package metadata.'
    timeout --kill-after=5s 45s sudo apt-get -o Acquire::Retries=1 \
        -o Acquire::http::Timeout=15 -o Acquire::https::Timeout=15 \
        -o APT::Update::Error-Mode=any update
    echo 'Downloading QEMU/OVMF packages before installation.'
    timeout --kill-after=5s 65s sudo apt-get -o Acquire::Retries=1 \
        -o Acquire::http::Timeout=15 -o Acquire::https::Timeout=15 \
        --download-only install -y --no-install-recommends qemu-system-x86 ovmf
    # Do not impose a separate timeout on a dpkg write. Package downloads
    # are complete, and this invocation cannot retrieve more packages.
    sudo apt-get --no-download install -y --no-install-recommends qemu-system-x86 ovmf
fi
ready || { echo 'QEMU/OVMF prerequisites unavailable after preparation.' >&2; exit 1; }
qemu-system-x86_64 --version
dpkg-query -W qemu-system-x86 ovmf
