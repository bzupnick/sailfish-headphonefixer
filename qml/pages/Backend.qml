import QtQuick 2.0
import Sailfish.Silica 1.0
import Nemo.DBus 2.0

// Talks to the user systemd instance and reads the watcher's status/log files.
QtObject {
    id: backend

    readonly property string unit: "headphonefixer-watcher.service"
    readonly property string onceUnit: "headphonefixer-now.service"
    readonly property string dataDir: StandardPaths.home + "/.local/share/headphonefixer"

    property bool running: false
    property bool enabledAtBoot: false
    property bool busy: false

    // from the status file
    property string state: "unknown"
    property string headset: "none"
    property string profile: "-"
    property string playback: "-"
    property string capture: "-"
    property int attempts: 0
    property string handsfree: "-"
    property string mode: "auto"
    property string speaker: "-"
    property string rootfix: "missing"
    property int updated: 0
    property string logText: ""

    property var systemd: DBusInterface {
        bus: DBus.SessionBus
        service: "org.freedesktop.systemd1"
        path: "/org/freedesktop/systemd1"
        iface: "org.freedesktop.systemd1.Manager"
    }

    function refresh() {
        systemd.typedCall("ListUnitsByNames",
            [{ "type": "as", "value": [unit] }],
            function (result) {
                if (result && result.length > 0) {
                    var r = result[0]
                    running = (r[3] === "active" || r[3] === "activating")
                }
            },
            function (err, msg) { console.log("ListUnitsByNames failed: " + err + " " + msg) })
        systemd.typedCall("GetUnitFileState",
            [{ "type": "s", "value": unit }],
            function (result) { enabledAtBoot = (result === "enabled" || result === "linked") },
            function (err, msg) { enabledAtBoot = false })
        readStatus()
        readLog()
    }

    function setRunning(on) {
        busy = true
        var method = on ? "StartUnit" : "StopUnit"
        systemd.typedCall(method,
            [{ "type": "s", "value": unit }, { "type": "s", "value": "replace" }],
            function () { busy = false; refreshTimer.restart() },
            function (err, msg) { busy = false; console.log(method + " failed: " + err + " " + msg); refresh() })
    }

    function setEnabledAtBoot(on) {
        busy = true
        var done = function () {
            systemd.call("Reload", [], function () { busy = false; refresh() },
                         function () { busy = false; refresh() })
        }
        if (on) {
            systemd.typedCall("EnableUnitFiles",
                [{ "type": "as", "value": [unit] }, { "type": "b", "value": false }, { "type": "b", "value": true }],
                done, function (err, msg) { busy = false; console.log("EnableUnitFiles failed: " + err + " " + msg); refresh() })
        } else {
            systemd.typedCall("DisableUnitFiles",
                [{ "type": "as", "value": [unit] }, { "type": "b", "value": false }],
                done, function (err, msg) { busy = false; console.log("DisableUnitFiles failed: " + err + " " + msg); refresh() })
        }
    }

    function fixNow() {
        busy = true
        systemd.typedCall("StartUnit",
            [{ "type": "s", "value": onceUnit }, { "type": "s", "value": "replace" }],
            function () { busy = false; refreshTimer.restart() },
            function (err, msg) { busy = false; console.log("fixNow failed: " + err + " " + msg) })
    }

    function readFile(name, cb) {
        var xhr = new XMLHttpRequest()
        xhr.onreadystatechange = function () {
            if (xhr.readyState === XMLHttpRequest.DONE) {
                cb(xhr.status === 200 || xhr.status === 0 ? xhr.responseText : "")
            }
        }
        xhr.open("GET", "file://" + dataDir + "/" + name + "?t=" + Date.now())
        xhr.send()
    }

    function readStatus() {
        readFile("status", function (text) {
            if (!text) { state = "unknown"; return }
            var lines = text.split("\n")
            for (var i = 0; i < lines.length; i++) {
                var kv = lines[i].split("=")
                if (kv.length < 2) continue
                var k = kv[0], v = kv.slice(1).join("=")
                if (k === "state") state = v
                else if (k === "headset") headset = v
                else if (k === "profile") profile = v
                else if (k === "playback") playback = v
                else if (k === "capture") capture = v
                else if (k === "attempts") attempts = parseInt(v) || 0
                else if (k === "handsfree") handsfree = v
                else if (k === "mode") mode = v
                else if (k === "speaker") speaker = v
                else if (k === "rootfix") rootfix = v
                else if (k === "updated") updated = parseInt(v) || 0
            }
        })
    }

    function readLog() {
        readFile("headphonefixer.log", function (text) {
            var lines = text ? text.split("\n") : []
            lines = lines.filter(function (l) { return l.length > 0 })
            logText = lines.slice(-40).reverse().join("\n")
        })
    }

    property Timer refreshTimer: Timer {
        interval: 3000; running: true; repeat: true
        onTriggered: backend.refresh()
    }

    Component.onCompleted: refresh()
}
