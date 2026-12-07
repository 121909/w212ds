#!/system/bin/sh
#
# Background monitor for zte_fw_cleanup.
# Periodically checks:
#   1. sing-box is running
#   2. Other Google services are reachable (sing-box proxy works)
#   3. Google Play Store (com.android.vending UID) is unreachable
# When all three hold, triggers one firewall cleanup via run.sh (with cooldown).
#
# Usage: monitor.sh [--once]

MODDIR=$(dirname "$0")
[ "$MODDIR" = "." ] && MODDIR=$(pwd)

PID_FILE="$MODDIR/monitor.pid"
SINGBOX_PROC="sing-box"
GOOGLE_PROBE_URL="https://www.google.com/generate_204"
PLAY_PROBE_URL="https://play.google.com"
PROBE_TIMEOUT=5
CHECK_INTERVAL=30
CLEANUP_COOLDOWN=120

ONCE=0
[ "$1" = "--once" ] && ONCE=1

WGET_BIN="/system/bin/wget"
[ -x "$WGET_BIN" ] || WGET_BIN=$(command -v wget 2>/dev/null)

if [ "$ONCE" -eq 0 ]; then
    if [ -f "$PID_FILE" ]; then
        OLD_PID=$(cat "$PID_FILE" 2>/dev/null)
        if [ -n "$OLD_PID" ] && kill -0 "$OLD_PID" 2>/dev/null; then
            exit 0
        fi
    fi
    echo $$ > "$PID_FILE"
    trap 'rm -f "$PID_FILE"' EXIT INT TERM
fi

get_vending_uid() {
    awk '$1=="com.android.vending"{print $2; exit}' /data/system/packages.list 2>/dev/null
}

probe_google_other() {
    [ -n "$WGET_BIN" ] || return 1
    "$WGET_BIN" --no-check-certificate --spider -T "$PROBE_TIMEOUT" -t 1 -q "$GOOGLE_PROBE_URL" >/dev/null 2>&1
}

probe_play_store() {
    [ -n "$WGET_BIN" ] || return 0
    vending_uid=$(get_vending_uid)
    [ -n "$vending_uid" ] || return 0
    # Run as com.android.vending UID with inet (3003) group so DNS works while UID firewall rules still apply.
    su "$vending_uid" -g "$vending_uid" -G 3003 -c \
        "$WGET_BIN --no-check-certificate --spider -T $PROBE_TIMEOUT -t 1 -q $PLAY_PROBE_URL" >/dev/null 2>&1
}

LAST_CLEANUP=0

check_once() {
    pidof "$SINGBOX_PROC" >/dev/null 2>&1 || return 0
    probe_google_other || return 0
    if probe_play_store; then
        return 0
    fi

    now=$(date +%s 2>/dev/null || echo 0)
    if [ "$LAST_CLEANUP" -eq 0 ] || [ "$now" -eq 0 ] || [ $((now - LAST_CLEANUP)) -ge "$CLEANUP_COOLDOWN" ]; then
        /system/bin/sh "$MODDIR/run.sh" monitor
        LAST_CLEANUP=$now
    fi
}

if [ "$ONCE" -eq 1 ]; then
    check_once
    exit 0
fi

while true; do
    check_once
    sleep "$CHECK_INTERVAL"
done
