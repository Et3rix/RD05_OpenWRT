#!/bin/sh
# Xiaomi Mi Router 4A Gigabit Edition (RD05)
# Unlock MTD write access & enable U-Boot/UART recovery flags before flashing OpenWrt.

set -e

echo "=== [1/3] Checking device & MTD partition table ==="
if [ ! -r /proc/mtd ]; then
    echo "ERROR: /proc/mtd not found!" >&2
    exit 1
fi
cat /proc/mtd

if command -v nvram >/dev/null 2>&1; then
    MODEL="$(nvram get model 2>/dev/null || true)"
    echo "NVRAM model: ${MODEL:-<empty>}"
    if [ -n "$MODEL" ] && [ "$MODEL" != "RD05" ]; then
        echo "ERROR: Router model is '$MODEL', NOT 'RD05'! Aborting to prevent bricking." >&2
        exit 1
    fi
fi

find_mtd() {
    awk -F: -v n="\"$1\"" '$0 ~ n {print $1; exit}' /proc/mtd
}

KMTD="$(find_mtd kernel)"
RMTD="$(find_mtd rootfs)"
OMTD="$(find_mtd overlay)"

if [ -z "$KMTD" ] || [ -z "$RMTD" ]; then
    echo "ERROR: Required MTD partitions 'kernel' and 'rootfs' not found!" >&2
    exit 1
fi

KSIZE="$(awk -v m="${KMTD}:" '$1 == m {print $2; exit}' /proc/mtd)"
if [ "$KSIZE" != "002f0000" ]; then
    echo "ERROR: Unexpected 'kernel' size '$KSIZE' (expected 002f0000 for RD05)! Aborting." >&2
    exit 1
fi

echo "Detected RD05 partitions: kernel=$KMTD (0x$KSIZE), rootfs=$RMTD, overlay=${OMTD:-none}"

echo "=== [2/3] Enabling U-Boot recovery & UART safety flags in NVRAM (if stock) ==="
if command -v nvram >/dev/null 2>&1; then
    nvram set uart_en=1 || true
    nvram set boot_wait=on || true
    nvram set bootdelay=3 || true
    nvram set flag_boot_success=1 || true
    nvram set flag_try_sys1_failed=0 || true
    nvram set flag_try_sys2_failed=0 || true
    nvram commit || true
    echo "NVRAM safety flags committed (uart_en=1, boot_wait=on, bootdelay=3)."
else
    echo "nvram utility not present (already running OpenWrt) - skipping."
fi

echo "=== [3/3] Unlocking MTD partitions (kernel, rootfs, overlay) ==="
mtd unlock kernel || true
mtd unlock rootfs || true
[ -n "$OMTD" ] && mtd unlock overlay || true

check_writable() {
    DEV="$1"
    LABEL="$2"
    if [ -r "/sys/class/mtd/$DEV/flags" ]; then
        FL="$(cat "/sys/class/mtd/$DEV/flags")"
        echo "  $DEV ($LABEL): flags=$FL"
        if [ $(( FL & 0x400 )) -eq 0 ]; then
            echo "ERROR: Partition $DEV ($LABEL) is READ-ONLY (flags=$FL)!" >&2
            echo "If you are on an older OpenWrt build with locked DTS, load unlock_mtd.ko first." >&2
            exit 1
        fi
    else
        echo "  $DEV ($LABEL): unlocked via mtd"
    fi
}

check_writable "$KMTD" "kernel"
check_writable "$RMTD" "rootfs"

echo "RD05_UNLOCK_OK"
