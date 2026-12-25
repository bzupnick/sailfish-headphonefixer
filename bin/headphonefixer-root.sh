#!/bin/sh
# Headphone Fixer root helper
#
# Runs as root, started by headphonefixer-root.path whenever the user-level
# watcher drops a request file into /run/headphonefixer.  It accepts exactly
# one command and nothing else:
#
#   restart-audio-hal <token>
#
# which kills the Android audio HAL process so that droid-hal-init respawns
# it (that also restarts audioserver).  This is the only known way, short of
# a reboot, to recover when the HAL refuses to reopen the speaker output
# after a PulseAudio crash.  Guards: never during a call, at most once per
# 5 minutes.  The outcome goes to /run/headphonefixer/result as
# "<token> ok|error <detail>" and to the journal (tag headphonefixer-root).

RUN=${HEADPHONEFIXER_RUN:-/run/headphonefixer}   # overridable for tests
REQ="$RUN/request"
RESULT="$RUN/result"
STAMP="$RUN/last-hal-restart"
MIN_INTERVAL=300

say() { logger -t headphonefixer-root "$*"; }
reply() { echo "$1 $2 $3" > "$RESULT.tmp" && mv "$RESULT.tmp" "$RESULT"; chmod 644 "$RESULT"; say "$2 $3"; }

[ -f "$REQ" ] || exit 0
line=$(head -n1 "$REQ" 2>/dev/null)
rm -f "$REQ"                      # consume first so the path unit never loops
set -- $line
cmd=$1; token=$2
[ -n "$token" ] || token=none

hal_pid() {
    # the vendor audio HAL; the copy inside the Android app container lives
    # under /system/bin and must not be touched
    ps -o pid,args 2>/dev/null | grep -E '/vendor/bin/hw/android\.hardware\.audio' | grep -v grep | awk '{print $1}' | head -1
}

in_call() {
    m=$(dbus-send --system --print-reply --reply-timeout=3000 --dest=org.ofono / \
        org.ofono.Manager.GetModems 2>/dev/null | grep -oE "/ril_[0-9]+" | head -1)
    [ -z "$m" ] && return 1
    dbus-send --system --print-reply --reply-timeout=3000 --dest=org.ofono "$m" \
        org.ofono.VoiceCallManager.GetCalls 2>/dev/null | grep -q "object path"
}

case "$cmd" in
restart-audio-hal)
    now=$(date +%s)
    last=$(cat "$STAMP" 2>/dev/null || echo 0)
    if [ $((now - last)) -lt "$MIN_INTERVAL" ]; then
        reply "$token" error "rate-limited: last HAL restart $((now - last))s ago"; exit 0
    fi
    if in_call; then
        reply "$token" error "call in progress"; exit 0
    fi
    old=$(hal_pid)
    if [ -z "$old" ]; then
        reply "$token" error "audio HAL process not found"; exit 0
    fi
    echo "$now" > "$STAMP"
    say "killing audio HAL pid $old on request"
    kill "$old" 2>/dev/null
    i=0
    while [ $i -lt 20 ]; do
        sleep 1; i=$((i+1))
        new=$(hal_pid)
        if [ -n "$new" ] && [ "$new" != "$old" ]; then
            reply "$token" ok "audio HAL restarted, pid $old -> $new"; exit 0
        fi
    done
    reply "$token" error "audio HAL did not come back within 20s"
    ;;
*)
    reply "$token" error "unknown command"
    ;;
esac
exit 0
