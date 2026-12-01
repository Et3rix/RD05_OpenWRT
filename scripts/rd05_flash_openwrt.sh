#!/bin/sh
# Xiaomi Mi Router 4A Gigabit Edition (RD05)
# Safe verified flash of OpenWrt kernel (cs6c) + rootfs (SquashFS via RAM-chroot)

set -e

EXP_KMD5="$1"
EXP_RMD5="$2"
KBIN="/tmp/kernel.bin"
RBIN="/tmp/rootfs.bin"

if [ -z "$EXP_KMD5" ] || [ -z "$EXP_RMD5" ]; then
    echo "Usage: $0 <kernel_md5> <rootfs_md5>" >&2
    exit 1
fi

echo "=== [1/5] Verifying uploaded images (MD5, magic headers, sizes) ==="
[ -f "$KBIN" ] || { echo "ERROR: $KBIN missing!" >&2; exit 1; }
[ -f "$RBIN" ] || { echo "ERROR: $RBIN missing!" >&2; exit 1; }

GOT_KMD5="$(md5sum "$KBIN" | awk '{print $1}')"
GOT_RMD5="$(md5sum "$RBIN" | awk '{print $1}')"
echo "  kernel.bin MD5: $GOT_KMD5 (expected $EXP_KMD5)"
echo "  rootfs.bin MD5: $GOT_RMD5 (expected $EXP_RMD5)"

if [ "$GOT_KMD5" != "$EXP_KMD5" ]; then
    echo "ERROR: kernel.bin MD5 mismatch! Aborting BEFORE touching flash." >&2
    exit 1
fi
if [ "$GOT_RMD5" != "$EXP_RMD5" ]; then
    echo "ERROR: rootfs.bin MD5 mismatch! Aborting BEFORE touching flash." >&2
    exit 1
fi

KMAGIC="$(dd if="$KBIN" bs=4 count=1 2>/dev/null)"
RMAGIC="$(dd if="$RBIN" bs=4 count=1 2>/dev/null)"
if [ "$KMAGIC" != "cs6c" ]; then
    echo "ERROR: kernel.bin lacks mandatory 'cs6c' header (got '$KMAGIC')! Aborting." >&2
    exit 1
fi
if [ "$RMAGIC" != "hsqs" ]; then
    echo "ERROR: rootfs.bin lacks SquashFS 'hsqs' header (got '$RMAGIC')! Aborting." >&2
    exit 1
fi

KBYTES="$(wc -c < "$KBIN")"
RBYTES="$(wc -c < "$RBIN")"
if [ "$KBYTES" -gt 3080192 ]; then
    echo "ERROR: kernel.bin too large ($KBYTES > 3080192)!" >&2
    exit 1
fi
if [ "$RBYTES" -gt 5439488 ]; then
    echo "ERROR: rootfs.bin too large ($RBYTES > 5439488)!" >&2
    exit 1
fi
echo "  Headers OK (cs6c / hsqs), sizes OK ($KBYTES B / $RBYTES B)."

echo "=== [2/5] Staging RAM chroot (/tmp/ramroot) BEFORE touching flash ==="
rm -rf /tmp/ramroot
mkdir -p /tmp/ramroot/bin /tmp/ramroot/sbin /tmp/ramroot/lib /tmp/ramroot/usr/lib /tmp/ramroot/dev /tmp/ramroot/proc
cp -L /bin/busybox /tmp/ramroot/bin/busybox
cp -L /sbin/mtd /tmp/ramroot/sbin/mtd
chmod +x /tmp/ramroot/bin/busybox /tmp/ramroot/sbin/mtd
cp -a /lib/*.so* /tmp/ramroot/lib/ 2>/dev/null || true
cp -a /usr/lib/libubox*.so* /usr/lib/libgcc*.so* /tmp/ramroot/usr/lib/ 2>/dev/null || true
mv "$RBIN" /tmp/ramroot/rootfs.bin

mount -o bind /dev /tmp/ramroot/dev 2>/dev/null || cp -a /dev/mtd* /dev/null /dev/console /dev/zero /tmp/ramroot/dev/
mount -t proc proc /tmp/ramroot/proc 2>/dev/null || true

TEST_RMD5="$(chroot /tmp/ramroot /bin/busybox md5sum /rootfs.bin | awk '{print $1}')"
if [ "$TEST_RMD5" != "$EXP_RMD5" ]; then
    echo "ERROR: RAM-chroot smoke test failed (MD5=$TEST_RMD5)! Aborting safely." >&2
    exit 1
fi
chroot /tmp/ramroot /sbin/mtd 2>&1 | grep -qi "Usage" || {
    echo "ERROR: RAM-chroot /sbin/mtd failed to execute! Aborting safely." >&2
    exit 1
}
echo "  RAM-chroot ready and verified!"

echo "=== [3/5] Clearing stock overlay partition (if present) ==="
if grep -q '"overlay"' /proc/mtd; then
    mtd unlock overlay || true
    mtd erase overlay || true
    echo "  Stock overlay erased."
else
    echo "  No stock 'overlay' partition - skipping."
fi

echo "=== [4/5] Flashing & verifying KERNEL (cs6c) ==="
mtd unlock kernel || true
mtd write "$KBIN" kernel
VOUT_K="$(mtd verify "$KBIN" kernel 2>&1)"
VRC_K=$?
echo "$VOUT_K"
if [ "$VRC_K" -ne 0 ] || ! echo "$VOUT_K" | grep -q "Success"; then
    echo "FATAL: kernel mtd verify FAILED! Stopping before rootfs." >&2
    exit 1
fi
echo "  KERNEL verified: Success!"
rm -f "$KBIN"

echo "=== [5/5] Stopping background services & flashing ROOTFS from RAM chroot ==="
for svc in nginx messagingagent miwifi-roam uhttpd rpcd dnsmasq odhcpd cron; do
    [ -x "/etc/init.d/$svc" ] && "/etc/init.d/$svc" stop >/dev/null 2>&1 || true
done
sync

chroot /tmp/ramroot /bin/busybox sh -c '
    /sbin/mtd unlock rootfs || true
    /sbin/mtd write /rootfs.bin rootfs || { echo "FATAL: rootfs write failed!" >&2; exit 1; }
    VOUT="$(/sbin/mtd verify /rootfs.bin rootfs 2>&1)"
    VRC=$?
    echo "$VOUT"
    if [ "$VRC" -ne 0 ] || ! echo "$VOUT" | /bin/busybox grep -q "Success"; then
        echo "FATAL: rootfs mtd verify FAILED! Router NOT rebooted!" >&2
        exit 1
    fi
    echo "RD05_FLASH_SUCCESS"
    /bin/busybox sync
    (/bin/busybox sleep 2; /bin/busybox reboot -f) </dev/null >/dev/null 2>&1 &
'
