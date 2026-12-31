import QtQuick
import QtQuick.Layouts
import Quickshell
import "../services"

Rectangle {
    id: root

    required property var entry

    readonly property bool hovered: hover.hovered
    readonly property bool critical: Boolean(entry) && entry.critical
    readonly property real progress: entry ? entry.progress : -1
    // Theme names only: no paths, URLs or image providers from the sender.
    readonly property string imageSource: {
        const name = entry ? entry.appIcon : "";
        return /^[A-Za-z0-9_+-][A-Za-z0-9._+-]*$/.test(name) ? Quickshell.iconPath(name, true) : "";
    }

    signal activated()
    signal closeRequested()

    function plain(value: string): string {
        return String(value || "").replace(/<\/?(a|b|i|u|img)(\s[^<>]*)?\/?>/gi, "");
    }

    implicitWidth: 360
    implicitHeight: content.implicitHeight + 20
    radius: Theme.radius
    color: critical ? Theme.surfaceElevated : Theme.surface
    border.width: critical ? 2 : 1
    border.color: critical ? Theme.urgent : Theme.border

    HoverHandler {
        id: hover
    }

    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
        onClicked: mouse => {
            if (mouse.button === Qt.RightButton) {
                NotificationService.dismissToasts();
            } else if (mouse.button === Qt.MiddleButton) {
                if (root.entry) root.entry.invokeDefault();
                root.closeRequested();
            } else {
                root.activated();
            }
        }
    }

    ColumnLayout {
        id: content
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: 10
        spacing: 6

        RowLayout {
            Layout.fillWidth: true
            spacing: 10

            Image {
                visible: root.imageSource.length > 0
                source: root.imageSource
                asynchronous: true
                fillMode: Image.PreserveAspectFit
                sourceSize.width: 96
                sourceSize.height: 96
                Layout.preferredWidth: 40
                Layout.preferredHeight: 40
                Layout.alignment: Qt.AlignTop
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 2

                Text {
                    Layout.fillWidth: true
                    text: root.entry ? root.entry.appName : ""
                    visible: text.length > 0
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize - 3
                }

                Text {
                    Layout.fillWidth: true
                    text: root.entry ? root.plain(root.entry.summary) : ""
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                    color: root.critical ? Theme.urgent : Theme.text
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize
                    font.weight: Font.DemiBold
                }

                Text {
                    Layout.fillWidth: true
                    text: root.entry ? root.plain(root.entry.body) : ""
                    visible: text.length > 0
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    maximumLineCount: 5
                    elide: Text.ElideRight
                    color: Theme.text
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize - 2
                }
            }

            Text {
                Layout.alignment: Qt.AlignTop
                text: "󰅖"
                color: closeMouse.containsMouse ? Theme.danger : Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.iconSize

                MouseArea {
                    id: closeMouse
                    anchors.fill: parent
                    anchors.margins: -6
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.closeRequested()
                }
            }
        }

        Rectangle {
            visible: root.progress >= 0
            Layout.fillWidth: true
            Layout.preferredHeight: 6
            radius: 3
            color: Theme.background

            Rectangle {
                width: parent.width * Math.max(0, root.progress)
                height: parent.height
                radius: parent.radius
                color: Theme.accent
            }
        }

        Flow {
            Layout.fillWidth: true
            spacing: 6
            visible: actionRepeater.count > 0

            Repeater {
                id: actionRepeater
                // Bounded, so that one sender cannot make a card taller than the screen.
                model: root.entry ? root.entry.actions.filter(a => a.identifier !== "default").slice(0, 6) : []

                delegate: Rectangle {
                    id: actionButton
                    required property var modelData

                    implicitWidth: Math.min(actionText.implicitWidth, content.width - 18) + 18
                    implicitHeight: actionText.implicitHeight + 8
                    radius: Theme.radius - 2
                    color: actionMouse.containsMouse ? Theme.surfaceHover : Theme.background

                    Text {
                        id: actionText
                        anchors.centerIn: parent
                        width: actionButton.width - 18
                        horizontalAlignment: Text.AlignHCenter
                        elide: Text.ElideRight
                        text: actionButton.modelData ? actionButton.modelData.text : ""
                        textFormat: Text.PlainText
                        color: Theme.accent
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 2
                    }

                    MouseArea {
                        id: actionMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: actionButton.modelData.invoke()
                    }
                }
            }
        }
    }
}
