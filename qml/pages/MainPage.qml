import QtQuick 2.0
import Sailfish.Silica 1.0
import Nemo.Configuration 1.0

Page {
    id: page

    Backend { id: backend }

    ConfigurationValue { id: modeSetting;    key: "/apps/headphonefixer/mode";    defaultValue: "auto" }
    ConfigurationValue { id: profileSetting; key: "/apps/headphonefixer/profile"; defaultValue: "a2dp_sink" }
    ConfigurationValue { id: notifySetting;  key: "/apps/headphonefixer/notify";  defaultValue: true }
    ConfigurationValue { id: autofixSetting; key: "/apps/headphonefixer/autofix"; defaultValue: true }

    // selector index <-> settings
    function selectorIndex() {
        if (modeSetting.value !== "manual") return 0
        switch (profileSetting.value) {
        case "a2dp_sink": return 1
        case "handsfree_head_unit": return 2
        case "a2dp_source": return 3
        case "off": return 4
        default: return 1
        }
    }
    function applySelector(index) {
        if (index === 0) {
            modeSetting.value = "auto"
        } else {
            profileSetting.value = ["", "a2dp_sink", "handsfree_head_unit", "a2dp_source", "off"][index]
            modeSetting.value = "manual"
        }
        backend.fixNow()   // apply right away instead of waiting for the next poll
    }

    function stateText() {
        var age = Math.floor(Date.now() / 1000) - backend.updated
        if (!backend.running) return qsTr("Watcher stopped")
        if (backend.updated === 0 || age > 15) return qsTr("Waiting for watcher")
        switch (backend.state) {
        case "idle":    return qsTr("No Bluetooth audio device connected")
        case "ok":      return qsTr("Music profile active")
        case "fixing":  return qsTr("Repairing A2DP link…")
        case "incall":  return qsTr("Call in progress, not touching audio")
        case "other":   return qsTr("Headset on profile: ") + backend.profile
        case "source":  return qsTr("Device is an audio source, ignored")
        case "gaveup":  return qsTr("Gave up after ") + backend.attempts + qsTr(" attempts")
        case "waiting": return qsTr("Headset connected, waiting for A2DP")
        case "manual":  return qsTr("Manual: ") + profileName(backend.profile)
        case "unavailable": return qsTr("Chosen profile not offered by headset right now")
        default:        return backend.state
        }
    }

    function profileName(p) {
        switch (p) {
        case "a2dp_sink": return qsTr("Music")
        case "handsfree_head_unit": return qsTr("Call")
        case "a2dp_source": return qsTr("Audio into phone")
        case "off": return qsTr("Off")
        default: return p
        }
    }

    function speakerText() {
        if (!backend.running) return qsTr("Not watched (watcher stopped)")
        switch (backend.speaker) {
        case "ok":      return qsTr("Speaker output OK")
        case "fixing":  return qsTr("Speaker output missing, fixing…")
        case "missing": return qsTr("Speaker output MISSING, reboot needed")
        default:        return qsTr("Speaker not judged (card in call mode)")
        }
    }
    function speakerColor() {
        if (!backend.running) return Theme.secondaryColor
        switch (backend.speaker) {
        case "ok": return "#48bb78"
        case "fixing": return Theme.highlightColor
        case "missing": return "#e53e3e"
        default: return Theme.secondaryColor
        }
    }

    function stateColor() {
        if (!backend.running) return Theme.secondaryColor
        switch (backend.state) {
        case "ok": case "manual": return "#48bb78"
        case "unavailable": return "#ed8936"
        case "fixing": return Theme.highlightColor
        case "gaveup": return "#e53e3e"
        default: return Theme.primaryColor
        }
    }

    SilicaFlickable {
        anchors.fill: parent
        contentHeight: column.height

        PullDownMenu {
            MenuItem {
                text: qsTr("Fix now")
                enabled: !backend.busy
                onClicked: backend.fixNow()
            }
            MenuItem {
                text: qsTr("Refresh")
                onClicked: backend.refresh()
            }
        }

        Column {
            id: column
            width: parent.width
            spacing: Theme.paddingMedium

            PageHeader { title: qsTr("Headphone Fixer") }

            TextSwitch {
                text: qsTr("Watcher running")
                description: qsTr("Checks every few seconds and repairs a backwards A2DP link")
                checked: backend.running
                automaticCheck: false
                enabled: !backend.busy
                onClicked: backend.setRunning(!backend.running)
            }

            TextSwitch {
                text: qsTr("Start at boot")
                checked: backend.enabledAtBoot
                automaticCheck: false
                enabled: !backend.busy
                onClicked: backend.setEnabledAtBoot(!backend.enabledAtBoot)
            }

            TextSwitch {
                text: qsTr("Notifications")
                description: qsTr("Banner when a link is repaired, given up on, music is moved to the speaker, or the phone's speaker output is lost")
                checked: notifySetting.value !== false && notifySetting.value !== "false"
                automaticCheck: false
                onClicked: notifySetting.value = !checked
            }

            SectionHeader { text: qsTr("Profile") }

            ComboBox {
                id: profileCombo
                label: qsTr("Headset profile")
                description: currentIndex === 0
                    ? qsTr("Watcher keeps the headset on Music and repairs it when needed")
                    : qsTr("Fixed by you; the watcher only applies this choice")
                currentIndex: selectorIndex()
                menu: ContextMenu {
                    MenuItem { text: qsTr("Automatic") }
                    MenuItem { text: qsTr("Music"); enabled: backend.playback === "yes" || backend.profile === "a2dp_sink" }
                    MenuItem { text: qsTr("Call"); enabled: backend.handsfree === "yes" || backend.profile === "handsfree_head_unit" }
                    MenuItem { text: qsTr("Audio into phone"); enabled: backend.capture === "yes" || backend.profile === "a2dp_source" }
                    MenuItem { text: qsTr("Off") }
                }
                onCurrentIndexChanged: if (currentIndex !== selectorIndex()) applySelector(currentIndex)
            }

            SectionHeader { text: qsTr("Status") }

            Label {
                x: Theme.horizontalPageMargin
                width: parent.width - 2 * x
                wrapMode: Text.Wrap
                text: stateText()
                color: stateColor()
                font.pixelSize: Theme.fontSizeLarge
            }

            DetailItem { label: qsTr("Headset"); value: backend.headset }
            DetailItem { label: qsTr("Card profile"); value: profileName(backend.profile) }
            DetailItem { label: qsTr("Mode"); value: backend.mode === "manual" ? qsTr("Manual") : qsTr("Automatic") }
            DetailItem { label: qsTr("Playback link"); value: backend.playback }
            DetailItem { label: qsTr("Capture link"); value: backend.capture }
            DetailItem { label: qsTr("Call link"); value: backend.handsfree }
            DetailItem { label: qsTr("Repair attempts"); value: backend.attempts }

            // Phone speaker watchdog
            Label {
                x: Theme.horizontalPageMargin
                width: parent.width - 2 * x
                wrapMode: Text.Wrap
                text: speakerText()
                color: speakerColor()
                font.pixelSize: Theme.fontSizeLarge
            }

            Label {
                visible: backend.running && backend.speaker === "missing"
                x: Theme.horizontalPageMargin
                width: parent.width - 2 * x
                wrapMode: Text.Wrap
                color: Theme.secondaryHighlightColor
                font.pixelSize: Theme.fontSizeSmall
                text: qsTr("The Android audio HAL refused to reopen the speaker after PulseAudio restarted, " +
                           "so ringtones and notification sounds are silent even though the volume " +
                           "settings look fine. Reboot the phone to get it back.")
            }

            TextSwitch {
                text: qsTr("Fix automatically")
                description: backend.rootfix === "available"
                    ? qsTr("When the speaker output disappears, restart the Android audio service through the root helper (never during a call, at most once per 5 minutes)")
                    : qsTr("Root helper not active; reinstall the package to enable it")
                checked: autofixSetting.value !== false && autofixSetting.value !== "false"
                automaticCheck: false
                enabled: backend.rootfix === "available"
                onClicked: autofixSetting.value = !checked
            }

            DetailItem { label: qsTr("Phone speaker"); value: backend.speaker === "ok" ? qsTr("OK") : backend.speaker === "fixing" ? qsTr("Fixing") : backend.speaker === "missing" ? qsTr("Missing") : qsTr("Not judged") }
            DetailItem { label: qsTr("Root helper"); value: backend.rootfix === "available" ? qsTr("Active") : qsTr("Not active") }

            Button {
                anchors.horizontalCenter: parent.horizontalCenter
                text: qsTr("Fix now")
                enabled: !backend.busy
                onClicked: backend.fixNow()
            }

            SectionHeader { text: qsTr("Log") }

            Label {
                x: Theme.horizontalPageMargin
                width: parent.width - 2 * x
                wrapMode: Text.Wrap
                font.pixelSize: Theme.fontSizeExtraSmall
                font.family: "Monospace"
                color: Theme.secondaryColor
                text: backend.logText.length > 0 ? backend.logText : qsTr("No activity yet")
            }

            SectionHeader { text: qsTr("About") }

            Label {
                x: Theme.horizontalPageMargin
                width: parent.width - 2 * x
                wrapMode: Text.Wrap
                font.pixelSize: Theme.fontSizeSmall
                color: Theme.secondaryColor
                text: qsTr("Some headsets set up the Bluetooth A2DP link in the wrong direction (headset to phone), " +
                           "so the phone never gets a music output and audio falls back to the speaker. " +
                           "The watcher detects that, reconnects A2DP from the phone side and selects the " +
                           "playback profile. It never acts during a call and never touches call audio. " +
                           "It also watches the phone's own speaker output, which can vanish after a " +
                           "PulseAudio crash. With the root helper it restarts the Android audio service " +
                           "to get it back; otherwise it warns you that a reboot is the only way.")
            }

            Item { width: 1; height: Theme.paddingLarge }
        }

        VerticalScrollDecorator { }
    }
}
