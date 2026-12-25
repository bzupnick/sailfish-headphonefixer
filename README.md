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
* **Speaker watchdog**: the watcher also checks that the phone's own
  speaker output exists. After a PulseAudio crash the Android audio HAL can
  refuse to reopen its output stream (`droid-util.c: Failed to open output
  stream: -22` in the journal); PulseAudio then comes back with inputs only,
  every ringtone and notification sound goes to the null sink, and the volume
  settings look perfectly normal. The watcher resets the Android card once
  and, if that does not help, asks the root helper (below) to restart the
  audio HAL and restarts PulseAudio. If that is disabled or fails it vibrates
  and posts a banner saying the phone needs a reboot. The app shows the
  speaker state under Status, with a "Fix automatically" switch.
* **Root helper** (`bin/headphonefixer-root.sh`): the only part that runs as
  root. A systemd path unit watches `/run/headphonefixer/request`; the user
  watcher writes one line there and the helper accepts exactly one command,
  `restart-audio-hal`, which kills the vendor audio HAL process so that
  droid-hal-init respawns it (audioserver restarts with it). It refuses during
  a call and runs at most once per 5 minutes. Everything else stays user level.

## Install

The phone needs no browser and no developer mode. You need the RPM file from
the [latest release](https://github.com/bzupnick/sailfish-headphonefixer/releases/latest)
on a computer, and a way to get it onto the phone.

**1. Allow the install.** On the phone, open *Settings → Untrusted software*
and enable *Allow untrusted software*. Turn it off again when you are done.

**2. Copy the RPM to the phone.** Any of these:

* *USB*: connect the phone, choose *File transfer (MTP)* on the phone, and
  copy the RPM into the phone's `Downloads` folder. Windows and Linux show
  the phone as a drive; macOS needs an MTP client such as Android File
  Transfer or OpenMTP.
* *Bluetooth*: pair the phone with the computer and send the RPM as a file.
  The phone asks to accept it and puts it in `Downloads`.
* *ssh/scp*, if developer mode is on:
  `scp headphonefixer-<ver>-1.noarch.rpm defaultuser@<phone-ip>:Downloads/`

**3. Install it.** On the phone, open *Settings → Storage*, tap the phone's
user data, browse to `Downloads`, and tap the RPM. Confirm the install
dialog. A file received over Bluetooth can also be opened from
*Settings → Transfers*.

If you prefer the terminal app (Fingerterm), this does the same:

    devel-su pkcon install-local -y ~/Downloads/headphonefixer-*.noarch.rpm

**4. Switch it on.** Open *Headphone Fixer* from the launcher and enable
*Watcher running* and *Start at boot*.

Updating is the same: copy the newer RPM over and open it. To remove the app,
long-press its icon in the launcher and choose uninstall, or run
`pkcon remove headphonefixer` as root.

## Build from source

    ./build.sh          # Sailfish Platform SDK via Docker
    ./build.sh local    # rpmbuild from Homebrew

The result is `build/RPMS/noarch/headphonefixer-<ver>-1.noarch.rpm`; install
it as above.

Runtime files it creates: `~/.local/share/headphonefixer/` (status + log) and the
systemd enable symlink under `~/.config/systemd/user/` when "Start at boot" is on.
