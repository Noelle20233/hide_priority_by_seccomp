#!/system/bin/sh
# KernelSU runs service.sh after boot; the watcher keeps running so the boot
# sequence is never blocked by HMA-OSS being slow to start.
MODDIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
STORE=/data/adb/cq_uid_seccomp
mkdir -p "$STORE" 2>/dev/null || true
chmod 700 "$STORE" 2>/dev/null || true
[ -f "$MODDIR/disable" ] && exit 0
( sh "$MODDIR/watcher.sh" >>"$STORE/sync.log" 2>&1 & )
exit 0