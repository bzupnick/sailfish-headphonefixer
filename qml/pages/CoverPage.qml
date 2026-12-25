import QtQuick 2.0
import Sailfish.Silica 1.0

CoverBackground {
    Backend { id: backend }

    Column {
        anchors.centerIn: parent
        width: parent.width - 2 * Theme.paddingLarge
        spacing: Theme.paddingSmall
        Label {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: "Headphone Fixer"
            color: Theme.highlightColor
        }
        Label {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            font.pixelSize: Theme.fontSizeSmall
            text: !backend.running ? qsTr("stopped")
                 : backend.speaker === "missing" ? qsTr("no speaker!")
                 : backend.speaker === "fixing" ? qsTr("fixing speaker")
                 : backend.state === "ok" ? qsTr("music OK")
                 : backend.state === "idle" ? qsTr("no headset")
                 : backend.state
        }
    }

    CoverActionList {
        CoverAction {
            iconSource: "image://theme/icon-cover-refresh"
            onTriggered: backend.fixNow()
        }
    }
}
