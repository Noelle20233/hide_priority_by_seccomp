#!/system/bin/sh
set -eu
MODDIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
. "$MODDIR/locale.sh"
ID=cq_uid_seccomp
STORE=/data/adb/cq_uid_seccomp
CURRENT=/data/adb/modules/$ID
PENDING=/data/adb/modules_update/$ID
ACTIVE=$STORE/config
MANUAL=$STORE/config.manual
SYNCED=$STORE/config.synced
MODE=$STORE/source-mode
LISTENER=$STORE/listener-mode
REPORT=$STORE/sync-report.json
PMALL=$STORE/pm.all
PMSYS=$STORE/pm.system
HMA_CONFIG=$STORE/hma-config
HMA_CACHE=$STORE/hma-cache
LKM=$STORE/lkm-rules
LKMNEW=$STORE/lkm-rules.new
LOCK=$STORE/.lock
LOG=$STORE/sync.log
CRITICAL='android com.android.systemui me.weishu.kernelsu me.bmax.apatch com.topjohnwu.magisk'

require_root() {
    [ "$(id -u)" = 0 ] || { cq_message '需要模块管理器的 Root 接口' 'The module manager Root interface is required' >&2; exit 1; }
}
require_root

limit() {
    seconds=$1
    shift
    if command -v timeout >/dev/null 2>&1; then
        timeout "$seconds" "$@"
    else
        "$@"
    fi
}
log_line() {
    printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null || printf '?')" "$*" >> "$LOG" 2>/dev/null || true
}
# The active file carries either legacy package lines or caller|targets lines.
# Limits match the native reader (1 MiB, 1024 callers, 1024 targets each).
validate_config() {
    [ -f "$1" ] || return 1
    [ "$(wc -c < "$1")" -le 1048575 ] || return 1
    awk '
        function pkg(s) { return s ~ /^[A-Za-z_][A-Za-z0-9_]*(\.[A-Za-z_][A-Za-z0-9_]*)+$/ }
        NR == 1 {
            if ($0 != "enabled=0" && $0 != "enabled=1") exit 1
            next
        }
        /^listener=[01]$/ {
            if (++listeners > 1) exit 1
            next
        }
        {
            i = index($0, "|")
            if (i > 0) {
                caller = substr($0, 1, i - 1)
                targets = substr($0, i + 1)
                if (!pkg(caller)) exit 1
                if (targets != "*") {
                    n = split(targets, a, ",")
                    if (n < 1 || n > 1024) exit 1
                    for (j = 1; j <= n; j++) {
                        if (a[j] !~ /^[0-9][0-9][0-9][0-9][0-9]$/) exit 1
                        v = a[j] + 0
                        if (v < 10000 || v > 19999) exit 1
                    }
                }
            } else if (!pkg($0)) {
                exit 1
            }
            callers++
            if (callers > 1024) exit 1
        }
        END { if (NR < 1) exit 1 }
    ' "$1"
}

# fgetpriority contract: one "callerAppId targetAppId" pair per line, with
# targetAppId optionally "*". It is app ids only, so no HMA/AGPL data crosses
# into the GPL-2.0-only LKM.
validate_lkm_rules() {
    [ -f "$1" ] || return 1
    [ "$(wc -c < "$1")" -le 1048575 ] || return 1
    awk '
        /^[[:space:]]*$/ { next }
        NF != 2 { exit 1 }
        {
            c = $1; t = $2
            if (c !~ /^[0-9][0-9][0-9][0-9][0-9]$/) exit 1
            v = c + 0
            if (v < 10000 || v > 19999) exit 1
            if (++n > 4096) exit 1
            if (t == "*") next
            if (t !~ /^[0-9][0-9][0-9][0-9][0-9]$/) exit 1
            v = t + 0
            if (v < 10000 || v > 19999) exit 1
            if (c == t) exit 1
        }
    ' "$1"
}

clear_lkm_rules() {
    : > "$STORE/.lkm.new" || return 1
    chmod 600 "$STORE/.lkm.new"
    mv -f "$STORE/.lkm.new" "$LKM"
}

# The manual editor still writes the original package list.
validate_manual() {
    [ -f "$1" ] || return 1
    [ "$(wc -c < "$1")" -le 32768 ] || return 1
    awk 'NR == 1 { if ($0 != "enabled=0" && $0 != "enabled=1") exit 1; next }
        { if (length($0) > 255 || $0 !~ /^[A-Za-z_][A-Za-z0-9_]*(\.[A-Za-z_][A-Za-z0-9_]*)+$/ || ++n > 128) exit 1 }
        END { if (NR < 1) exit 1 }' "$1"
}

read_mode() {
    value=$(head -n 1 "$MODE" 2>/dev/null | tr -d '\r' || true)
    case "$value" in manual|hma-oss) printf '%s\n' "$value" ;; *) printf 'manual\n' ;; esac
}

read_enabled() {
    value=$(head -n 1 "$ACTIVE" 2>/dev/null | tr -d '\r' || true)
    case "$value" in enabled=0) printf 'enabled=0\n' ;; *) printf 'enabled=1\n' ;; esac
}

read_listener() {
    value=$(head -n 1 "$LISTENER" 2>/dev/null | tr -d '\r' || true)
    case "$value" in 1) printf '1\n' ;; *) printf '0\n' ;; esac
}

copy_config() {
    target=$1
    [ -d "$target" ] || return 0
    cp "$ACTIVE" "$target/config.new"
    chmod 644 "$target/config.new"
    chcon u:object_r:system_file:s0 "$target/config.new" 2>/dev/null || true
    mv -f "$target/config.new" "$target/config"
}

sync_config() {
    copy_config "$MODDIR"
    [ "$CURRENT" = "$MODDIR" ] || copy_config "$CURRENT"
    [ "$PENDING" = "$MODDIR" ] || copy_config "$PENDING"
}

install_active() {
    source=$1
    validate_config "$source" || return 1
    previous=$STORE/.active.previous
    cp "$ACTIVE" "$previous" 2>/dev/null || : > "$previous"
    enabled=$(head -n 1 "$source" 2>/dev/null | tr -d '\r' || true)
    case "$enabled" in enabled=0|enabled=1) ;; *) enabled=enabled=1 ;; esac
    {
        printf '%s\n' "$enabled"
        printf 'listener=%s\n' "$(read_listener)"
        awk 'NR > 1 && $0 != "listener=0" && $0 != "listener=1"' "$source"
    } > "$STORE/.active.new"
    if ! validate_config "$STORE/.active.new"; then
        rm -f "$STORE/.active.new"
        return 1
    fi
    chmod 600 "$STORE/.active.new"
    mv -f "$STORE/.active.new" "$ACTIVE"
    sync_config
    old_listener=$(awk -F= '/^listener=/{print $2; exit}' "$previous")
    [ -n "$old_listener" ] || old_listener=1
    if [ "$(head -n 1 "$previous")" != "$(head -n 1 "$ACTIVE")" ] || [ "$old_listener" != "$(read_listener)" ]; then
        { awk 'NR > 1 && $0 != "listener=0" && $0 != "listener=1"' "$previous"
          awk 'NR > 1 && $0 != "listener=0" && $0 != "listener=1"' "$ACTIVE"
        } | sed '/^$/d' | sed 's/|.*//' | sort -u > "$STORE/.affected"
    else
        normalize "$previous" > "$STORE/.old.rules"
        normalize "$ACTIVE" > "$STORE/.new.rules"
        awk -F '\t' 'NR == FNR { old[$1] = $2; next }
            { new[$1] = $2 }
            END {
                for (p in old) if (old[p] != new[p]) print p
                for (p in new) if (!(p in old)) print p
            }' "$STORE/.old.rules" "$STORE/.new.rules" > "$STORE/.affected"
    fi
    while IFS= read -r package; do
        [ -n "$package" ] || continue
        case " $CRITICAL " in *" $package "*) continue ;; esac
        limit 5 am force-stop --user current "$package" >/dev/null 2>&1 || true
    done < "$STORE/.affected"
    rm -f "$STORE/.old.rules" "$STORE/.new.rules" "$STORE/.affected" "$previous"
}

normalize() {
    awk 'NR > 1 && $0 != "listener=0" && $0 != "listener=1" {
        i = index($0, "|")
        if (i > 0) print substr($0, 1, i - 1) "\t" substr($0, i + 1)
        else if ($0 != "") print $0 "\t*"
    }' "$1"
}

init_config() {
    mkdir -p "$STORE"
    chmod 700 "$STORE"
    [ -x "$MODDIR/sync-tool" ] || chmod 755 "$MODDIR/sync-tool" 2>/dev/null || true
    [ -f "$MODE" ] || printf 'manual\n' > "$MODE"
    if [ ! -f "$LISTENER" ]; then
        active_listener=$(awk -F= '/^listener=/{print $2; exit}' "$ACTIVE" 2>/dev/null || true)
        case "$active_listener" in 1) printf '1\n' > "$LISTENER" ;; *) printf '0\n' > "$LISTENER" ;; esac
    fi
    mode=$(read_mode)
    if [ ! -f "$MANUAL" ]; then
        if [ "$mode" = manual ] && [ -f "$ACTIVE" ] && validate_config "$ACTIVE"; then
            { head -n 1 "$ACTIVE"
              awk 'NR > 1 && $0 != "listener=0" && $0 != "listener=1"' "$ACTIVE"
            } > "$MANUAL"
        else
            cp "$MODDIR/defaults" "$MANUAL"
        fi
        chmod 600 "$MANUAL"
    fi
    if [ ! -f "$ACTIVE" ]; then
        if [ "$mode" = hma-oss ] && [ -s "$SYNCED" ]; then
            cp "$SYNCED" "$ACTIVE"
        else
            cp "$MANUAL" "$ACTIVE"
            mode=manual
            printf 'manual\n' > "$MODE"
        fi
        chmod 600 "$ACTIVE"
    fi
    if ! validate_config "$ACTIVE"; then
        cp "$MANUAL" "$ACTIVE"
        chmod 600 "$ACTIVE"
        printf 'manual\n' > "$MODE"
    fi
    active_listener=$(awk -F= '/^listener=/{print $2; exit}' "$ACTIVE" 2>/dev/null || true)
    if [ "$active_listener" != "$(read_listener)" ]; then
        { head -n 1 "$ACTIVE"
          printf 'listener=%s\n' "$(read_listener)"
          awk 'NR > 1 && $0 != "listener=0" && $0 != "listener=1"' "$ACTIVE"
        } > "$STORE/.active.upgrade"
        if validate_config "$STORE/.active.upgrade"; then
            chmod 600 "$STORE/.active.upgrade"
            mv -f "$STORE/.active.upgrade" "$ACTIVE"
        else
            rm -f "$STORE/.active.upgrade"
        fi
    fi
    sync_config
}

acquire_lock() {
    if mkdir "$LOCK" 2>/dev/null; then
        printf '%s\n' "$$" > "$LOCK/pid"
        trap 'rm -rf "$LOCK"' EXIT INT TERM HUP
        return 0
    fi
    holder=$(cat "$LOCK/pid" 2>/dev/null || true)
    if [ -n "$holder" ] && kill -0 "$holder" 2>/dev/null; then
        lock_time=$(stat -c %Y "$LOCK" 2>/dev/null || printf '0')
        now=$(date +%s 2>/dev/null || printf '0')
        if [ "$now" -gt 0 ] && [ $((now - lock_time)) -lt 300 ]; then
            return 1
        fi
    fi
    rm -rf "$LOCK"
    mkdir "$LOCK" 2>/dev/null || return 1
    printf '%s\n' "$$" > "$LOCK/pid"
    trap 'rm -rf "$LOCK"' EXIT INT TERM HUP
}

release_lock() {
    rm -rf "$LOCK"
    trap - EXIT INT TERM HUP
}

report_error() {
    printf '{"ok":false,"error":"%s"}\n' "$1" > "$REPORT.new" 2>/dev/null || true
    mv -f "$REPORT.new" "$REPORT" 2>/dev/null || true
    printf '%s\n' "$1" > "$STORE/last-error" 2>/dev/null || true
}

find_hma_dir() {
    best=
    best_time=-1
    for dir in /data/misc/hide_my_applist* /data/system/hide_my_applist*; do
        [ -f "$dir/config.json" ] || continue
        when=$(stat -c %Y "$dir/config.json" 2>/dev/null || printf '0')
        if [ "$when" -gt "$best_time" ]; then
            best=$dir
            best_time=$when
        fi
    done
    [ -n "$best" ] && printf '%s\n' "$best"
}

# pm and cmd need app_process/binder and are unavailable in some root shells.
# /data/system/packages.list is a text database maintained by the platform:
#   package appId debug dataPath seinfo gids profileableFromShell version #   profileable installSource
# The last field is @system, @product, an installer package or @null.
load_packages() {
    : > "$STORE/pm.all.new"
    : > "$STORE/pm.system.new"
    if [ -r /data/system/packages.list ]; then
        awk -v sys="$STORE/pm.system.new" '
            NF >= 2 && $2 ~ /^[0-9]+$/ {
                printf "package:%s uid:%s\n", $1, $2
                if ($NF == "@system" || $NF == "@product") print "package:" $1 > sys
            }' /data/system/packages.list > "$STORE/pm.all.new" 2>/dev/null || true
        if [ -s "$STORE/pm.all.new" ]; then
            printf 'packages.list\n' > "$STORE/package-source"
            return 0
        fi
    fi
    base=
    if [ -d /data/user/0 ]; then
        base=/data/user/0
    elif [ -d /data/data ]; then
        base=/data/data
    fi
    if [ -n "$base" ]; then
        for app_dir in "$base"/*; do
            [ -d "$app_dir" ] || continue
            name=${app_dir##*/}
            uid=$(stat -c %u "$app_dir" 2>/dev/null || true)
            [ -n "$uid" ] || continue
            printf 'package:%s uid:%s\n' "$name" "$uid" >> "$STORE/pm.all.new"
        done
        if [ -s "$STORE/pm.all.new" ]; then
            printf 'data-user\n' > "$STORE/package-source"
            return 0
        fi
    fi
    if limit 20 pm list packages -U --user 0 > "$STORE/pm.all.new" 2>/dev/null; then :; else rm -f "$STORE/pm.all.new"; fi
    if [ -s "$STORE/pm.all.new" ]; then
        if limit 10 pm list packages -s > "$STORE/pm.system.new" 2>/dev/null; then :; else : > "$STORE/pm.system.new"; fi
        printf 'pm\n' > "$STORE/package-source"
        return 0
    fi
    if limit 20 cmd package list packages -U --user 0 > "$STORE/pm.all.new" 2>/dev/null; then :; else rm -f "$STORE/pm.all.new"; fi
    if [ -s "$STORE/pm.all.new" ]; then
        : > "$STORE/pm.system.new"
        printf 'cmd\n' > "$STORE/package-source"
        return 0
    fi
    report_error "cannot read the installed package list (packages.list, app data dirs, pm and cmd failed)"
    return 1
}
do_sync() {
    if ! acquire_lock; then
        report_error "another sync is already running"
        log_line "sync skipped: lock held"
        return 1
    fi
    : >> "$LOG" 2>/dev/null || true
    if [ -f "$LOG" ] && [ "$(wc -c < "$LOG")" -gt 262144 ]; then
        mv -f "$LOG" "$LOG.old" 2>/dev/null || true
    fi
    dir=$(find_hma_dir || true)
    if [ -z "$dir" ]; then
        report_error "HMA-OSS config.json was not found"
        log_line "sync failed: no HMA-OSS data dir"
        release_lock
        return 1
    fi
    log_line "sync start dir=$dir mode=$(read_mode)"
    cache=
    if [ -f "$dir/preset_cache_v2.json" ]; then
        cache=$dir/preset_cache_v2.json
    elif [ -f "$dir/preset_cache.json" ]; then
        cache=$dir/preset_cache.json
    fi
    if ! load_packages; then
        log_line "sync failed: package list"
        release_lock
        return 1
    fi
    tool=$MODDIR/sync-tool
    if [ ! -x "$tool" ]; then
        chmod 755 "$tool" 2>/dev/null || true
    fi
    source_label=$(head -n 1 "$STORE/package-source" 2>/dev/null || printf 'unknown')
    set -- --config "$dir/config.json" --packages "$STORE/pm.all.new" \
           --system "$STORE/pm.system.new" --system-source "$source_label" \
           --out "$STORE/config.synced.new" --report "$REPORT.new" \
           --lkm-out "$LKMNEW"
    [ -z "$cache" ] || set -- "$@" --preset-cache "$cache"
    rm -f "$STORE/config.synced.new" "$REPORT.new" "$LKMNEW"
    rc=0
    limit 25 "$tool" "$@" >>"$LOG" 2>&1 || rc=$?
    if [ "$rc" -ne 0 ] || [ ! -s "$STORE/config.synced.new" ] || ! grep -q '"ok":true' "$REPORT.new" 2>/dev/null; then
        log_line "sync failed: sync-tool rc=$rc"
        if [ -s "$REPORT.new" ]; then
            mv -f "$REPORT.new" "$REPORT"
        else
            report_error "sync-tool failed with code $rc"
        fi
        rm -f "$STORE/config.synced.new" "$LKMNEW"
        release_lock
        return 1
    fi
    log_line "sync ok"
    enabled=$(read_enabled)
    if [ "$enabled" = enabled=0 ]; then
        : > "$LKMNEW"
    fi
    if [ ! -f "$LKMNEW" ]; then
        report_error "generated fgetpriority rules are missing"
        rm -f "$STORE/config.synced.new"
        release_lock
        return 1
    fi
    # The kernel table is capped at 4096 pairs. Keep the Zygisk config complete
    # and give the LKM the first 4096 generated pairs instead of failing sync.
    if [ "$(wc -l < "$LKMNEW")" -gt 4096 ]; then
        head -n 4096 "$LKMNEW" > "$LKMNEW.cap"
        mv -f "$LKMNEW.cap" "$LKMNEW"
        log_line "lkm-rules truncated to 4096 pairs"
    fi
    if ! validate_lkm_rules "$LKMNEW"; then
        report_error "generated fgetpriority rules are invalid"
        rm -f "$STORE/config.synced.new" "$LKMNEW"
        release_lock
        return 1
    fi
    chmod 600 "$LKMNEW"
    { printf '%s\n' "$enabled"; tail -n +2 "$STORE/config.synced.new"; } > "$STORE/config.synced.merged"
    if ! validate_config "$STORE/config.synced.merged"; then
        report_error "generated configuration is invalid"
        rm -f "$STORE/config.synced.new" "$STORE/config.synced.merged" "$LKMNEW"
        release_lock
        return 1
    fi
    chmod 600 "$STORE/config.synced.merged"
    mv -f "$STORE/config.synced.merged" "$SYNCED"
    mv -f "$LKMNEW" "$LKM"
    mv -f "$REPORT.new" "$REPORT"
    mv -f "$STORE/pm.all.new" "$PMALL"
    mv -f "$STORE/pm.system.new" "$PMSYS"
    printf '%s\n' "$dir/config.json" > "$HMA_CONFIG"
    printf '%s\n' "$cache" > "$HMA_CACHE"
    rm -f "$STORE/last-error"
    if [ "$(read_mode)" = hma-oss ]; then
        install_active "$SYNCED" || true
    fi
    release_lock
    return 0
}

switch_mode() {
    wanted=$1
    case "$wanted" in manual|hma-oss) ;; *) return 1 ;; esac
    old_mode=$(read_mode)
    if [ "$wanted" = hma-oss ]; then
        printf 'hma-oss\n' > "$MODE"
        if ! do_sync; then
            printf '%s\n' "$old_mode" > "$MODE"
            return 1
        fi
    else
        install_active "$MANUAL" || return 1
        printf 'manual\n' > "$MODE"
        # Manual mode has no HMA-expanded pair set; never leave stale kernel
        # pairs hiding apps after the source changed.
        clear_lkm_rules || true
        rm -f "$STORE/last-error"
    fi
    return 0
}

set_enabled() {
    value=$1
    case "$value" in 0|1) ;; *) return 1 ;; esac
    line=enabled=$value
    temp=$STORE/.enabled.new
    { printf '%s\n' "$line"; tail -n +2 "$ACTIVE"; } > "$temp"
    chmod 600 "$temp"
    validate_config "$temp" || { rm -f "$temp"; return 1; }
    install_active "$temp" || { rm -f "$temp"; return 1; }
    rm -f "$temp"
    backing=$MANUAL
    [ "$(read_mode)" = hma-oss ] && backing=$SYNCED
    if [ -f "$backing" ]; then
        { printf '%s\n' "$line"; tail -n +2 "$backing"; } > "$STORE/.backing.new"
        chmod 600 "$STORE/.backing.new"
        mv -f "$STORE/.backing.new" "$backing"
    fi
    if [ "$value" = 1 ]; then
        rm -f "$CURRENT/disable" "$PENDING/disable"
    fi
    if [ "$(read_mode)" = hma-oss ] && [ "$value" = 1 ]; then
        do_sync >/dev/null 2>&1 || true
    else
        clear_lkm_rules || true
    fi
    rm -f "$STORE/last-error"
}

set_listener() {
    value=$1
    case "$value" in 0|1) ;; *) return 1 ;; esac
    printf '%s\n' "$value" > "$LISTENER"
    install_active "$ACTIVE" || return 1
    rm -f "$STORE/last-error"
}

status_json() {
    enabled=false
    [ "$(head -n 1 "$ACTIVE")" = enabled=1 ] && enabled=true
    listener=false
    [ "$(read_listener)" = 1 ] && listener=true
    disabled=false
    [ ! -f "$CURRENT/disable" ] || disabled=true
    pending=false
    [ ! -f "$CURRENT/update" ] || pending=true
    version=$(sed -n 's/^version=//p' "$MODDIR/module.prop" 2>/dev/null | head -n 1 | tr -d '\r')
    case "$version" in ''|*[!0-9A-Za-z._+-]*) version=unknown ;; esac
    mode=$(read_mode)
    printf '{"mode":"%s","listener":%s,"enabled":%s,"moduleDisabled":%s,"pendingUpdate":%s,"version":"%s","packages":[' \
        "$mode" "$listener" "$enabled" "$disabled" "$pending" "$version"
    if [ "$mode" = manual ]; then
        comma=
        tail -n +2 "$MANUAL" | while IFS= read -r package; do
            [ -n "$package" ] || continue
            printf '%s"%s"' "$comma" "$package"
            comma=,
        done
    fi
    printf ']'
    if [ "$mode" = hma-oss ]; then
        printf ',"sync":'
        if [ -s "$REPORT" ] && [ "$(head -c 1 "$REPORT")" = '{' ]; then
            cat "$REPORT"
        else
            printf '{"ok":false,"error":"not synced yet"}'
        fi
    else
        printf ',"sync":null'
    fi
    if [ -s "$STORE/last-error" ]; then
        printf ',"error":"%s"' "$(head -n 1 "$STORE/last-error" | tr -d '"\\')"
    fi
    printf '}\n'
}

diag_text() {
    mode=$(read_mode)
    enabled=$(read_enabled)
    enabled=${enabled#enabled=}
    dirs=
    for dir in /data/misc/hide_my_applist* /data/system/hide_my_applist*; do
        [ -f "$dir/config.json" ] && dirs="$dirs $dir"
    done
    [ -n "$dirs" ] || dirs=none
    chosen=$(find_hma_dir || true)
    [ -n "$chosen" ] || chosen=missing
    cache=none
    if [ -n "$chosen" ] && [ "$chosen" != missing ]; then
        if [ -f "$chosen/preset_cache_v2.json" ]; then
            cache=$chosen/preset_cache_v2.json
        elif [ -f "$chosen/preset_cache.json" ]; then
            cache=$chosen/preset_cache.json
        fi
    fi
    tool=missing
    tool_version=-
    if [ -x "$MODDIR/sync-tool" ]; then
        tool=ok
        tool_version=$(limit 5 "$MODDIR/sync-tool" --version 2>&1 | head -n 1 || true)
        [ -n "$tool_version" ] || tool_version=no-output
    fi
    pm_all=0
    [ -s "$PMALL" ] && pm_all=$(wc -l < "$PMALL")
    pm_system=0
    [ -s "$PMSYS" ] && pm_system=$(wc -l < "$PMSYS")
    lock_pid=none
    [ -d "$LOCK" ] && lock_pid=$(cat "$LOCK/pid" 2>/dev/null || printf '?')
    last=$(head -n 1 "$STORE/last-error" 2>/dev/null || true)
    [ -n "$last" ] || last=none
    log_bytes=0
    [ -s "$LOG" ] && log_bytes=$(wc -c < "$LOG")
    package_source=$(head -n 1 "$STORE/package-source" 2>/dev/null || true)
    [ -n "$package_source" ] || package_source=none
    listener=$(read_listener)
    version=$(sed -n 's/^version=//p' "$MODDIR/module.prop" 2>/dev/null | head -n 1 | tr -d '\r')
    {
        printf 'version=%s\n' "$version"
        printf 'mode=%s\n' "$mode"
        printf 'enabled=%s\n' "$enabled"
        printf 'hma_dirs=%s\n' "$dirs"
        printf 'chosen=%s\n' "$chosen"
        printf 'preset_cache=%s\n' "$cache"
        printf 'sync_tool=%s\n' "$tool"
        printf 'sync_tool_version=%s\n' "$tool_version"
        printf 'pm_all_lines=%s\n' "$pm_all"
        printf 'pm_system_lines=%s\n' "$pm_system"
        printf 'package_source=%s\n' "$package_source"
        printf 'lock_pid=%s\n' "$lock_pid"
        printf 'last_error=%s\n' "$last"
        printf 'log_bytes=%s\n' "$log_bytes"
    } > "$STORE/diag.txt"
    printf '{"ok":true,"text":"'
    tr -d '"\\' < "$STORE/diag.txt" | awk '{ printf "%s\\n", $0 }'
    printf '"}\n'
}

case "${1:-status}" in
    init)
        init_config
        ;;
    status)
        init_config
        status_json
        ;;
    save)
        init_config
        encoded=${2:-}
        [ "${#encoded}" -le 44000 ] || { cq_message '配置过长' 'The configuration is too large' >&2; exit 1; }
        case "$encoded" in ''|*[!A-Za-z0-9+/=]*) cq_message '配置编码无效' 'Invalid configuration encoding' >&2; exit 1 ;; esac
        temp="$STORE/incoming.$$"
        trap 'rm -f "$temp" "$temp.sorted"' EXIT
        printf '%s' "$encoded" | base64 -d > "$temp"
        validate_manual "$temp" || { cq_message '包名格式无效或超过 128 项' 'Invalid package names or more than 128 entries' >&2; exit 1; }
        { head -n 1 "$temp"; tail -n +2 "$temp" | sort -u; } > "$temp.sorted"
        chmod 600 "$temp.sorted"
        mv -f "$temp.sorted" "$MANUAL"
        if [ "$(read_mode)" = manual ]; then
            install_active "$MANUAL"
            if [ "$(head -n 1 "$MANUAL")" = enabled=1 ]; then
                rm -f "$CURRENT/disable" "$PENDING/disable"
            fi
        fi
        rm -f "$STORE/last-error"
        rm -f "$temp"
        trap - EXIT
        status_json
        ;;
    sync)
        init_config
        do_sync || true
        status_json
        ;;
    source)
        init_config
        case "${2:-}" in
            manual|hma-oss) switch_mode "${2}" || true ;;
            *) report_error "invalid rule source" ;;
        esac
        status_json
        ;;
    listener)
        init_config
        set_listener "${2:-}" || { cq_message '无效的监听器设置' 'Invalid listener setting' >&2; exit 1; }
        status_json
        ;;
    enable)
        init_config
        set_enabled "${2:-}" || { cq_message '无效开关值' 'Invalid switch value' >&2; exit 1; }
        status_json
        ;;
    diag)
        init_config
        diag_text
        ;;
    details)
        init_config
        caller=${2:-}
        case "$caller" in ''|*[!A-Za-z0-9_.]*) printf '{"ok":false,"error":"invalid caller"}\n'; exit 0 ;; esac
        if [ ! -s "$PMALL" ] || [ ! -f "$HMA_CONFIG" ]; then
            printf '{"ok":false,"error":"sync first"}\n'
            exit 0
        fi
        set -- --config "$(head -n 1 "$HMA_CONFIG")" --packages "$PMALL" --system "$PMSYS" --list "$caller"
        cache=$(head -n 1 "$HMA_CACHE" 2>/dev/null || true)
        [ -z "$cache" ] || set -- "$@" --preset-cache "$cache"
        json=$("$MODDIR/sync-tool" "$@" 2>/dev/null) || true
        if [ -n "$json" ]; then
            printf '%s\n' "$json"
        else
            printf '{"ok":false,"error":"cannot list targets"}\n'
        fi
        ;;
    *)
        cq_message '未知操作' 'Unknown operation' >&2
        exit 1
        ;;
esac