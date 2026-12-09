#!/bin/sh
# ax-linux.sh - resolve the runtime root, then delegate to ax.sh
# 1) AX_RUNTIME_ROOT if set
# 2) a mounted AXRT/AXMAC partition
# 3) the same partition as the launcher (linux-x64/ next to bin/)
if [ -z "${AX_RUNTIME_ROOT:-}" ]; then
    for label in AXRT AXMAC; do
        dev="/dev/disk/by-label/$label"
        [ -e "$dev" ] || continue
        mnt=$(findmnt -n -o TARGET --source "$dev" 2>/dev/null || true)
        if [ -n "$mnt" ]; then
            AX_RUNTIME_ROOT=$mnt
            break
        fi
    done
fi
if [ -z "${AX_RUNTIME_ROOT:-}" ]; then
    for mnt in /mnt/axrt /media/*/AXRT /run/media/*/AXRT /Volumes/AXMAC; do
        if [ -d "$mnt" ]; then
            AX_RUNTIME_ROOT=$mnt
            break
        fi
    done
fi
if [ -z "${AX_RUNTIME_ROOT:-}" ]; then
    ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd -P)
    if [ -d "$ROOT/linux-x64" ]; then
        AX_RUNTIME_ROOT=$ROOT
    fi
fi
if [ -z "${AX_RUNTIME_ROOT:-}" ]; then
    echo "ax: no runtime root found (need AXRT/AXMAC mounted or linux-x64/ next to bin/)" >&2
    exit 3
fi
export AX_RUNTIME_ROOT
exec sh "$(dirname "$0")/ax.sh" "$@"
