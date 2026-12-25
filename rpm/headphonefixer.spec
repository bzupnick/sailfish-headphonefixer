Name:       headphonefixer
Summary:    Keeps Bluetooth headphones playing music, not the speaker
Version:    0.8.0
Release:    1
License:    MIT
URL:        https://github.com/bzupnick/sailfish-headphonefixer
Source0:    %{name}-%{version}.tar.gz
BuildRequires: pkgconfig(dbus-1)
Obsoletes:  a2dpfix < 1.0
Requires:   sailfishsilica-qt5 >= 0.10.9
Requires:   libsailfishapp
Requires:   nemo-qml-plugin-dbus-qt5
Requires:   nemo-qml-plugin-configuration-qt5
Requires:   dconf
Requires:   pulseaudio
Requires:   dbus
Requires:   systemd

%description
Some headsets (for example the Soundcore Space A40) initiate the Bluetooth
A2DP setup themselves and configure the phone's receive endpoint, so the
phone never gets a music output and audio plays from the speaker. This
package ships a user-level watcher that detects the backwards link,
reconnects A2DP from the phone side and selects the playback profile, plus a
small Silica app to switch it on and off and see what it did. The watcher
also notices when the phone's own speaker output disappears (the Android
audio HAL refusing to reopen it after a PulseAudio crash); a small root
helper, started on request through a systemd path unit, restarts the audio
HAL so no reboot is needed. The helper accepts exactly one command.

%prep
%setup -q

%build
gcc -O2 -Wall -o headphonefixer-keepalive src/headphonefixer-keepalive.c $(pkg-config --cflags --libs dbus-1)

%install
rm -rf %{buildroot}
install -d %{buildroot}%{_datadir}/%{name}/bin
install -d %{buildroot}%{_datadir}/%{name}/qml/pages
install -d %{buildroot}%{_datadir}/applications
install -d %{buildroot}%{_userunitdir}
install -d %{buildroot}%{_unitdir}
install -d %{buildroot}%{_tmpfilesdir}
install -m 755 bin/headphonefixer-watcher.sh %{buildroot}%{_datadir}/%{name}/bin/
install -m 755 headphonefixer-keepalive %{buildroot}%{_datadir}/%{name}/bin/
install -m 755 bin/headphonefixer-root.sh %{buildroot}%{_datadir}/%{name}/bin/
install -m 644 systemd/headphonefixer-root.path %{buildroot}%{_unitdir}/
install -m 644 systemd/headphonefixer-root.service %{buildroot}%{_unitdir}/
install -m 644 tmpfiles/headphonefixer.conf %{buildroot}%{_tmpfilesdir}/
install -m 644 qml/headphonefixer.qml %{buildroot}%{_datadir}/%{name}/qml/
install -m 644 qml/pages/*.qml %{buildroot}%{_datadir}/%{name}/qml/pages/
install -m 644 headphonefixer.desktop %{buildroot}%{_datadir}/applications/
install -m 644 systemd/headphonefixer-watcher.service %{buildroot}%{_userunitdir}/
install -m 644 systemd/headphonefixer-now.service %{buildroot}%{_userunitdir}/
for s in 86 108 128 172; do
  install -d %{buildroot}%{_datadir}/icons/hicolor/${s}x${s}/apps
  install -m 644 icons/headphonefixer-$s.png %{buildroot}%{_datadir}/icons/hicolor/${s}x${s}/apps/%{name}.png
done

%post
systemd-tmpfiles --create %{_tmpfilesdir}/headphonefixer.conf >/dev/null 2>&1 || :
systemctl daemon-reload >/dev/null 2>&1 || :
systemctl enable --now headphonefixer-root.path >/dev/null 2>&1 || :

%preun
if [ "$1" = 0 ]; then
    systemctl disable --now headphonefixer-root.path >/dev/null 2>&1 || :
    systemctl stop headphonefixer-root.service >/dev/null 2>&1 || :
fi

%postun
systemctl daemon-reload >/dev/null 2>&1 || :

%files
%defattr(-,root,root,-)
%{_datadir}/%{name}
%{_datadir}/applications/%{name}.desktop
%{_datadir}/icons/hicolor/*/apps/%{name}.png
%{_userunitdir}/headphonefixer-watcher.service
%{_userunitdir}/headphonefixer-now.service
%{_unitdir}/headphonefixer-root.path
%{_unitdir}/headphonefixer-root.service
%{_tmpfilesdir}/headphonefixer.conf
