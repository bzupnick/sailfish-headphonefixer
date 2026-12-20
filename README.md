# Headphone Fixer for Sailfish OS

Keeps Bluetooth headphones playing music instead of the phone speaker.

Tested on a Commodore Callback 8020 (Sailfish OS 5.3) with Soundcore Space A40
headphones. Nothing in it is device specific; any headset that advertises an
A2DP source role can trigger the problem it fixes.

Some headsets (e.g. Soundcore Space A40) initiate the A2DP setup themselves
and configure the phone's *receive* endpoint. The phone then has a
headset-to-phone stream, PulseAudio never gets a playback sink, ohmd never
routes music to the headset, and audio plays from the speaker. BlueZ logs
`SET_CONFIGURATION request rejected: Stream End Point in Use (19)`.

The watcher (a shell script run as a user systemd service) detects that
state, drops the backwards session, reconnects A2DP from the phone side and
selects the playback profile. It skips devices that are genuine audio
sources and never acts while a call is active.

The Silica app switches the watcher on/off, enables it at boot, shows status
and a log, and has a "Fix now" action.

## How it works

* **Watcher** (`bin/headphonefixer-watcher.sh`): a POSIX shell script run as a
  user systemd service. It blocks on `pactl subscribe`, so it uses no CPU
  between PulseAudio events, and holds an mce CPU keepalive while it works so
  the phone cannot suspend halfway through a repair. It also moves music
  streams that the policy daemon left parked on the null sink, and falls back
  to the speaker when the headset disconnects.
* **App** (`qml/`): a Silica page that switches the watcher on and off,
  enables it at boot, shows status and a log, posts a "Fix now" one-shot, and
  lets you pin the headset to Music, Call, Audio into phone, or Off instead
  of automatic repair.
* No root at runtime. The RPM only places files; everything else runs as the
  logged-in user.

## Build

    ./build.sh          # Sailfish Platform SDK via Docker
    ./build.sh local    # rpmbuild from Homebrew

## Install (on the phone, as root)

    pkcon install-local -y headphonefixer-<ver>.noarch.rpm   # replaces the old a2dpfix package

## Remove

    pkcon remove -y headphonefixer

Runtime files it creates: `~/.local/share/headphonefixer/` (status + log) and the
systemd enable symlink under `~/.config/systemd/user/` when "Start at boot" is on.
