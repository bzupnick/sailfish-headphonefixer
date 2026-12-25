#!/bin/sh
# Headphone Fixer watcher
#
# Some headsets (e.g. Soundcore Space A40) initiate the Bluetooth A2DP setup
# themselves and configure the phone's A2DP *receive* endpoint, so the phone
# ends up with a headset-to-phone stream, PulseAudio never gets a playback
# sink, and music falls back to the speaker.  This watcher notices that state,
# drops the backwards session, reconnects A2DP from the phone side and selects
# the playback profile.  It runs as the normal user and needs no root.
#
# It also watches the phone's own speaker output: after a PulseAudio crash the
# Android audio HAL can refuse to reopen the output stream, so the Android
# card comes back with inputs only and every ringtone and notification sound
# goes to the null sink while the volume settings look fine.  The watcher
# tries a card reset, then (if the root helper from this package is enabled
# and the app's "Fix automatically" switch is on) asks it to restart the audio
# HAL and restarts PulseAudio, and otherwise says loudly (vibration + banner)
# that the phone needs a reboot.
#
# Usage: headphonefixer-watcher.sh          run forever (systemd user service); reacts to
#                                    PulseAudio events, with a slow heartbeat
#        headphonefixer-watcher.sh --once   single repair pass, then exit

A2DP_SOURCE=0000110a-0000-1000-8000-00805f9b34fb   # local playback side
A2DP_SINK=0000110b-0000-1000-8000-00805f9b34fb     # headset playback side
HEARTBEAT=20   # seconds between checks when no PulseAudio event arrives
MAX_ATTEMPTS=3
DATA="$HOME/.local/share/headphonefixer"
LOG="$DATA/headphonefixer.log"
STATUS="$DATA/status"
ONCE=0
[ "$1" = "--once" ] && ONCE=1

mkdir -p "$DATA"
[ -z "$DBUS_SESSION_BUS_ADDRESS" ] && export DBUS_SESSION_BUS_ADDRESS="unix:path=${XDG_RUNTIME_DIR:-/run/user/100000}/dbus/user_bus_socket"

# user choice from the app (dconf): mode = auto|manual, profile = a2dp_sink|handsfree_head_unit|a2dp_source|off
setting() {
    dconf read "/apps/headphonefixer/$1" 2>/dev/null | sed "s/^'//; s/'\$//"
}

# Keep the CPU awake while we work: Sailfish suspends the device when the
# screen is off, which freezes every sleep in user space. mce drops a CPU
# keepalive as soon as the requesting D-Bus connection closes, so a one-shot
# dbus-send cannot hold one; the small compiled helper stays connected for
# up to 60 s and is stopped when the check is done.
KEEPALIVE="$(dirname "$0")/headphonefixer-keepalive"
ka_pid=""
keepalive_start() {
    [ -x "$KEEPALIVE" ] || return 0
    [ -n "$ka_pid" ] && return 0
    "$KEEPALIVE" 60 >/dev/null 2>&1 &
    ka_pid=$!
}
keepalive_stop() {
    [ -n "$ka_pid" ] && { kill "$ka_pid" 2>/dev/null; wait "$ka_pid" 2>/dev/null; ka_pid=""; }
}

# system notification banner (off when the app's Notifications switch is off)
notify() {
    [ "$(setting notify)" = "false" ] && return 0
    gdbus call --session --dest org.freedesktop.Notifications \
        --object-path /org/freedesktop/Notifications \
        --method org.freedesktop.Notifications.Notify -- \
        "Headphone Fixer" 0 "icon-m-bluetooth" "Headphone Fixer" "$*" "[]" \
        "{\"x-nemo-preview-summary\": <\"Headphone Fixer\">, \"x-nemo-preview-body\": <\"$*\">, \"urgency\": <byte 1>}" \
        -1 >/dev/null 2>&1
}

# vibration through the feedback daemon; works even when no audio sink exists
buzz() {
    gdbus call --system --dest com.nokia.NonGraphicFeedback1.Backend \
        --object-path /com/nokia/NonGraphicFeedback1 \
        --method com.nokia.NonGraphicFeedback1.Play "vibra" \
        "{\"media.vibra\": <true>, \"media.audio\": <false>}" >/dev/null 2>&1
}

log() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') $*" >> "$LOG"
    logger -t headphonefixer "$*" 2>/dev/null
    # keep the log short
    if [ "$(wc -l < "$LOG")" -gt 300 ]; then
        tail -n 200 "$LOG" > "$LOG.tmp" && mv "$LOG.tmp" "$LOG"
    fi
}

# status <state> <headset> <profile> <playback> <capture> <attempts>
status() {
    {
        echo "updated=$(date +%s)"
        echo "state=$1"
        echo "headset=$2"
        echo "profile=$3"
        echo "playback=$4"
        echo "capture=$5"
        echo "attempts=$6"
        echo "handsfree=${handsfree:--}"
        echo "mode=${mode:-auto}"
        echo "wanted=${wanted:-}"
        echo "speaker=${speaker:--}"
        echo "rootfix=${rootfix:-missing}"
    } > "$STATUS.tmp" && mv "$STATUS.tmp" "$STATUS"
}

# Move music streams (media.role x-maemo) that are stranded on the null sink
# (where the policy daemon parks them during output changes) or, with "any",
# also on the speaker, to the given sink.
reroute() {   # $1 = target sink name, $2 = fromnull|any
    sinks=$(pactl list sinks short 2>/dev/null) || return
    tgt=$(echo "$sinks" | awk -v n="$1" '$2==n{print $1}')
    [ -z "$tgt" ] && return
    nul=$(echo "$sinks" | awk '$2=="sink.null"{print $1}')
    prim=$(echo "$sinks" | awk '$2=="sink.primary_output"{print $1}')
    pactl list sink-inputs 2>/dev/null | awk '
        /^Sink Input #/ { id=substr($3,2) }
        /^\tSink: /     { s=$2 }
        /media.role = "x-maemo"/ { print id, s }' | while read id s; do
        [ "$s" = "$tgt" ] && continue
        if [ "$s" = "$nul" ] || { [ "$2" = "any" ] && [ "$s" = "$prim" ]; }; then
            pactl move-sink-input "$id" "$1" 2>/dev/null && { log "moved music stream $id to $1"; echo "$id"; }
        fi
    done
}

profile_available() {   # $1 = card block, $2 = profile
    [ "$2" = "off" ] && return 0
    [ "$(card_field "$1" "$2")" = "yes" ]
}

in_call() {
    m=$(dbus-send --system --print-reply --reply-timeout=3000 --dest=org.ofono / \
        org.ofono.Manager.GetModems 2>/dev/null | grep -oE "/ril_[0-9]+" | head -1)
    [ -z "$m" ] && return 1
    dbus-send --system --print-reply --reply-timeout=3000 --dest=org.ofono "$m" \
        org.ofono.VoiceCallManager.GetCalls 2>/dev/null | grep -q "object path"
}

dev_path_for() {   # $1 = MAC with underscores
    busctl --system tree org.bluez 2>/dev/null | grep -oE "/org/bluez/hci[0-9]+/dev_$1" | head -1
}

dev_prop() {       # $1 = path, $2 = property name
    dbus-send --system --print-reply --reply-timeout=3000 --dest=org.bluez "$1" \
        org.freedesktop.DBus.Properties.Get string:org.bluez.Device1 "string:$2" 2>/dev/null
}

card_field() {     # $1 = card block, $2 = profile name -> "yes"/"no"/""
    echo "$1" | grep -m1 "$2:" | grep -oE "available: [a-z]+" | cut -d' ' -f2
}

attempts=0
last_card=""
last_state=""
speaker=-            # ok|fixing|missing|- (not judged: no Android card, or it is in a call mode)
speaker_state=""     # last judged value, for one notification per episode
rootfix=missing      # available when the root helper's path unit is active
RUN=/run/headphonefixer

have_droid_sink() {
    pactl list sinks short 2>/dev/null | grep -q "module-droid-card"
}

rootfix_check() {
    if [ "$(systemctl is-active headphonefixer-root.path 2>/dev/null)" = "active" ] && [ -w "$RUN" ]; then
        rootfix=available
    else
        rootfix=missing
    fi
}

# Ask the root helper to restart the Android audio HAL, then restart our
# PulseAudio so it reopens the speaker.  Returns 0 when the sink is back.
root_fix_speaker() {
    token="$$-$(date +%s)"
    rm -f "$RUN/result" 2>/dev/null
    echo "restart-audio-hal $token" > "$RUN/request" || { log "cannot write $RUN/request"; return 1; }
    log "asked the root helper to restart the audio HAL"
    i=0; res=""
    while [ $i -lt 30 ]; do
        sleep 1; i=$((i+1))
        if [ -f "$RUN/result" ]; then
            res=$(head -n1 "$RUN/result" 2>/dev/null)
            case "$res" in "$token "*) break ;; esac
            res=""
        fi
    done
    case "$res" in
        "$token ok"*)  log "root helper: ${res#"$token" }" ;;
        "")            log "root helper did not answer within 30s"; return 1 ;;
        *)             log "root helper: ${res#"$token" }"; return 1 ;;
    esac
    log "restarting PulseAudio to reopen the speaker output"
    systemctl --user restart pulseaudio 2>/dev/null
    i=0
    while [ $i -lt 15 ]; do
        sleep 1; i=$((i+1))
        have_droid_sink && return 0
    done
    return 1
}

# Phone speaker watchdog. $cards must already hold `pactl list cards`.
speaker_check() {
    dcard=$(echo "$cards" | grep -oE "Name: droid_card\.[A-Za-z0-9_]+" | head -1 | cut -d' ' -f2)
    [ -z "$dcard" ] && { speaker=-; return; }
    dblock=$(echo "$cards" | awk -v c="$dcard" '$0 ~ "Name: "c {f=1} f')
    dactive=$(echo "$dblock" | grep -m1 "Active Profile:" | awk '{print $3}')
    # call/ringtone modes have no sinks by design; only judge the normal profile
    [ "$dactive" = "default" ] || { speaker=-; return; }
    if have_droid_sink; then
        speaker=ok
        if [ "$speaker_state" = "missing" ]; then
            log "phone speaker output is back"
            notify "Phone speaker output is back"
        fi
        speaker_state=ok
        return
    fi
    speaker=missing
    [ "$speaker_state" = "missing" ] && return
    in_call && return
    held=0; [ -z "$ka_pid" ] && { keepalive_start; held=1; }
    speaker=fixing; status "${last_state:-idle}" none - - - 0
    log "phone speaker output missing: Android card $dcard is on profile default but has no sink; resetting the card"
    pactl set-card-profile "$dcard" off >/dev/null 2>&1; sleep 2
    pactl set-card-profile "$dcard" default >/dev/null 2>&1; sleep 3
    if have_droid_sink; then
        speaker=ok; speaker_state=ok
        log "card reset brought the speaker output back"
        notify "Phone speaker output was missing and has been restored"
    elif [ "$rootfix" = "available" ] && [ "$(setting autofix)" != "false" ] && root_fix_speaker; then
        speaker=ok; speaker_state=ok
        log "speaker output is back after the audio HAL restart"
        buzz
        notify "Phone speaker output was lost; restarted the audio service and got it back"
    else
        speaker=missing; speaker_state=missing
        if [ "$rootfix" = "available" ] && [ "$(setting autofix)" != "false" ]; then
            log "audio HAL restart did not bring the speaker back. Reboot needed."
        else
            log "card reset did not help; the audio HAL refuses to open the output stream (see journal: droid-util.c Failed to open output stream). Reboot needed, or enable the automatic fix in the app."
        fi
        buzz
        notify "Phone speaker output is gone: ringtones and notification sounds are silent until you reboot"
    fi
    [ "$held" = 1 ] && keepalive_stop
}

check() {

    mode=$(setting mode); [ "$mode" = "manual" ] || mode=auto
    wanted=$(setting profile); handsfree=-
    rootfix_check
    cards=$(pactl list cards 2>/dev/null) || { speaker=-; status idle none - - - 0; [ "$ONCE" = 1 ] && exit 0; return; }
    speaker_check
    card=$(echo "$cards" | grep -oE "Name: bluez_card\.[0-9A-F_]+" | head -1 | cut -d' ' -f2)
    if [ -z "$card" ]; then
        attempts=0
        if [ -n "$last_card" ]; then
            log "headset disconnected"
            if ! in_call; then
                moved=$(reroute sink.primary_output fromnull)
                [ -n "$moved" ] && notify "Headset disconnected, music moved to the speaker"
            fi
        fi
        last_card=""
        [ "$last_state" != "idle" ] && log "no Bluetooth audio device connected"
        last_state=idle
        status idle none - - - 0
        [ "$ONCE" = 1 ] && exit 0
        return
    fi
    if [ "$card" != "$last_card" ]; then
        attempts=0; last_card="$card"
    fi

    block=$(echo "$cards" | awk -v c="$card" '$0 ~ "Name: "c {f=1} f')
    active=$(echo "$block" | grep -m1 "Active Profile:" | awk '{print $3}')
    playback=$(card_field "$block" a2dp_sink)
    capture=$(card_field "$block" a2dp_source)
    handsfree=$(card_field "$block" handsfree_head_unit)
    mode=$(setting mode); [ "$mode" = "manual" ] || mode=auto
    wanted=$(setting profile)
    mac=${card#bluez_card.}
    dev=$(dev_path_for "$mac")
    name=$(dev_prop "$dev" Alias | grep -oE 'string "[^"]*"' | cut -d'"' -f2)
    [ -z "$name" ] && name="$mac"

    # Manual mode: apply the profile chosen in the app, never auto-repair.
    if [ "$mode" = "manual" ]; then
        case "$wanted" in a2dp_sink|handsfree_head_unit|a2dp_source|off) ;; *) wanted=a2dp_sink ;; esac
        if [ "$active" = "$wanted" ]; then
            [ "$last_state" != "manual" ] && log "$name: manual mode, profile $wanted active"
            last_state=manual
            status manual "$name" "$active" "$playback" "$capture" "$attempts"
            if [ "$active" = "a2dp_sink" ]; then
                reroute "bluez_sink.$mac.a2dp_sink" any >/dev/null
            elif ! in_call; then
                reroute sink.primary_output fromnull >/dev/null
            fi
        elif in_call; then
            last_state=incall
            status incall "$name" "$active" "$playback" "$capture" "$attempts"
        elif ! profile_available "$block" "$wanted"; then
            [ "$last_state" != "unavailable" ] && log "$name: requested profile $wanted is not available right now"
            last_state=unavailable
            status unavailable "$name" "$active" "$playback" "$capture" "$attempts"
        else
            log "$name: manual mode, switching profile $active -> $wanted"
            pactl set-card-profile "$card" "$wanted"
            sleep 1
            if [ "$wanted" = "a2dp_sink" ]; then
                reroute "bluez_sink.$mac.a2dp_sink" any >/dev/null
            else
                reroute sink.primary_output fromnull >/dev/null
            fi
            last_state=manual
            status manual "$name" "$wanted" "$playback" "$capture" "$attempts"
        fi
        [ "$ONCE" = 1 ] && exit 0
        return
    fi

    # Healthy: playback profile active.
    if [ "$active" = "a2dp_sink" ]; then
        [ "$last_state" != "ok" ] && log "$name: A2DP playback active"
        last_state=ok
        status ok "$name" "$active" "$playback" "$capture" "$attempts"
        reroute "bluez_sink.$mac.a2dp_sink" any >/dev/null
        [ "$ONCE" = 1 ] && exit 0
        return
    fi

    # A call is routed through the handsfree profile; leave it alone.
    if [ "$active" != "off" ]; then
        last_state=other
        status other "$name" "$active" "$playback" "$capture" "$attempts"
        [ "$ONCE" = 1 ] && exit 0
        return
    fi

    if in_call; then
        last_state=incall
        status incall "$name" "$active" "$playback" "$capture" "$attempts"
        [ "$ONCE" = 1 ] && exit 0
        return
    fi

    # Case 1: playback link exists but nobody selected it.
    if [ "$playback" = "yes" ]; then
        if [ "$ONCE" = 1 ] || [ "$attempts" -lt "$MAX_ATTEMPTS" ]; then
            attempts=$((attempts+1))
            log "$name: playback link present but profile off; selecting it (attempt $attempts)"
            pactl set-card-profile "$card" a2dp_sink && { sleep 1; reroute "bluez_sink.$mac.a2dp_sink" any >/dev/null; }
        fi
        last_state=fixing
        status fixing "$name" "$active" "$playback" "$capture" "$attempts"
        [ "$ONCE" = 1 ] && exit 0
        return
    fi

    # Case 2: the backwards session (headset -> phone).
    if [ "$capture" = "yes" ] && [ -n "$dev" ]; then
        if [ "$ONCE" != 1 ] && [ "$attempts" -ge "$MAX_ATTEMPTS" ]; then
            if [ "$last_state" != "gaveup" ]; then
                log "$name: giving up after $attempts attempts"
                notify "Could not get $name onto the music profile; music stays on the speaker"
                in_call || reroute sink.primary_output fromnull >/dev/null
            fi
            last_state=gaveup
            status gaveup "$name" "$active" "$playback" "$capture" "$attempts"
            return
        fi
        # Only act on devices that can actually play audio (advertise A2DP Sink).
        if ! dev_prop "$dev" UUIDs | grep -q "$A2DP_SINK"; then
            [ "$last_state" != "source" ] && log "$name: is an audio source, not a headset; leaving it alone"
            last_state=source
            status source "$name" "$active" "$playback" "$capture" "$attempts"
            [ "$ONCE" = 1 ] && exit 0
            return
        fi
        attempts=$((attempts+1))
        last_state=fixing
        status fixing "$name" "$active" "$playback" "$capture" "$attempts"
        log "$name: backwards A2DP session; reconnecting from phone side (attempt $attempts)"
        dbus-send --system --print-reply --reply-timeout=15000 --dest=org.bluez "$dev" \
            org.bluez.Device1.DisconnectProfile "string:$A2DP_SOURCE" >/dev/null 2>&1
        sleep 2
        if dbus-send --system --print-reply --reply-timeout=30000 --dest=org.bluez "$dev" \
            org.bluez.Device1.ConnectProfile "string:$A2DP_SINK" >/dev/null 2>&1; then
            sleep 3
            if in_call; then
                log "$name: call started during repair; not touching the profile"
            else
                now=$(pactl list cards | awk -v c="$card" '$0 ~ "Name: "c {f=1} f' | grep -m1 "Active Profile:" | awk '{print $3}')
                if [ "$now" = "off" ]; then
                    pactl set-card-profile "$card" a2dp_sink && { log "$name: playback profile selected"; notify "Repaired A2DP link to $name"; sleep 1; reroute "bluez_sink.$mac.a2dp_sink" any >/dev/null; }
                elif [ "$now" = "a2dp_sink" ]; then
                    log "$name: repaired, system selected the playback profile itself"
                    notify "Repaired A2DP link to $name"
                    reroute "bluez_sink.$mac.a2dp_sink" any >/dev/null
                else
                    log "$name: profile is now $now; leaving it"
                fi
            fi
        else
            log "$name: A2DP reconnect refused by headset"
            [ "$attempts" -ge "$MAX_ATTEMPTS" ] || notify "$name refused the A2DP reconnect, retrying"
        fi
        [ "$ONCE" = 1 ] && exit 0
        sleep 5
        return
    fi

    last_state=waiting
    status waiting "$name" "$active" "$playback" "$capture" "$attempts"
    [ "$ONCE" = 1 ] && exit 0
}

if [ "$ONCE" = 1 ]; then
    keepalive_start
    check
    keepalive_stop
    exit 0
fi

self_mtime=$(stat -c %Y "$0" 2>/dev/null)
log "watcher started (event driven, heartbeat ${HEARTBEAT}s)"

# Event loop. `pactl subscribe` prints a line whenever a card, sink or stream
# changes; a heartbeat line is injected every $HEARTBEAT seconds. Both write
# into a FIFO that this (main) shell reads, so there is no pipeline to get
# stuck in and we can exec a new copy of ourselves after an upgrade. If
# PulseAudio goes away, the heartbeat writer notices, says so, and we
# reconnect.
FIFO="$DATA/events.fifo"
sub=""; hb=""

start_writers() {
    rm -f "$FIFO"; mkfifo "$FIFO" || { log "cannot create $FIFO"; sleep 10; return 1; }
    exec 3<> "$FIFO"          # open read/write so writers never block or EPIPE
    pactl subscribe >&3 2>/dev/null &
    sub=$!
    ( while kill -0 "$sub" 2>/dev/null; do sleep "$HEARTBEAT"; echo "Event 'heartbeat'"; done
      echo "Event 'pa-gone'" ) >&3 &
    hb=$!
}

stop_writers() {
    [ -n "$sub" ] && kill "$sub" 2>/dev/null
    [ -n "$hb" ] && kill "$hb" 2>/dev/null
    exec 3<&- 2>/dev/null
    rm -f "$FIFO"
}

trap 'stop_writers; exit 0' TERM INT

start_writers || exit 1
keepalive_start; check; keepalive_stop

while read -r line <&3; do
    case "$line" in
        *pa-gone*)
            log "lost PulseAudio event stream; reconnecting in 5s"
            stop_writers; sleep 5
            start_writers || exit 1
            continue
            ;;
        *heartbeat*)
            check
            ;;
        *" on card "*|*" on sink "*|*" on sink-input "*|*" on server"*)
            keepalive_start; sleep 1; check; keepalive_stop
            ;;
        *) continue ;;
    esac
    if [ "$(stat -c %Y "$0" 2>/dev/null)" != "$self_mtime" ]; then
        log "watcher script updated on disk; restarting"
        stop_writers
        exec "$0"
    fi
done
log "event stream closed unexpectedly; exiting for systemd to restart"
stop_writers
exit 1
