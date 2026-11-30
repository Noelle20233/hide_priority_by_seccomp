#!/system/bin/sh
MODDIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
STORE=/data/adb/cq_uid_seccomp
PIDFILE=$STORE/watcher.pid
LOG=$STORE/sync.log

if [ -f "$PIDFILE" ]; then
    previous=$(cat "$PIDFILE" 2>/dev/null || true)
    if [ -n "$previous" ] && kill -0 "$previous" 2>/dev/null; then
        exit 0
    fi
fi
printf '%s\n' "$$" > "$PIDFILE" 2>/dev/null || true

cleanup() { rm -f "$PIDFILE"; }
trap cleanup EXIT INT TERM HUP

wait_boot() {
    count=0
    while [ "$(getprop sys.boot_completed 2>/dev/null | tr -d '\r')" != 1 ] && [ "$count" -lt 120 ]; do
        sleep 5
        count=$((count + 1))
    done
}

mode() {
    head -n 1 "$STORE/source-mode" 2>/dev/null | tr -d '\r'
}

signature() {
    # A package install can change an app id; remap before the next launch.
    stat -c '%n:%Y:%s' /data/system/packages.list /data/system/packages.xml 2>/dev/null || true
    for dir in /data/misc/hide_my_applist* /data/system/hide_my_applist*; do
        [ -f "$dir/config.json" ] || continue
        stat -c '%n:%Y:%s' "$dir/config.json" "$dir/preset_cache_v2.json" "$dir/preset_cache.json" \
            2>/dev/null || true
    done
    printf '|%s\n' "$(mode)"
}

wait_boot
sh "$MODDIR/control.sh" init >/dev/null 2>&1

last=
if [ "$(mode)" = hma-oss ] && [ ! -f "$MODDIR/disable" ]; then
    last=$(signature)
    sh "$MODDIR/control.sh" sync auto >/dev/null 2>&1
fi

while [ -d "$MODDIR" ]; do
    sleep 20
    [ -d "$MODDIR" ] || break
    if [ -f "$MODDIR/disable" ] || [ "$(mode)" != hma-oss ]; then
        last=
        continue
    fi
    current=$(signature)
    [ "$current" = "$last" ] && continue
    last=$current
    sh "$MODDIR/control.sh" sync auto >/dev/null 2>&1
done