import QtQuick
import QtQuick.Layouts
import "../components"
import "../services"

IslandPill {
    id: root

    property var widgetConfig: ({})
    property string screenName: ""
    property var shellState: null

    readonly property string widgetId: (widgetConfig && widgetConfig.id) ? String(widgetConfig.id) : "recording"
    readonly property bool widgetVisible: RecordingService.recording
    readonly property bool popoverOpen: Boolean(
        RecordingService.recording
        && shellState
        && shellState.activePopoverId === root.widgetId
        && shellState.activePopoverScreen === root.screenName
    )

    hovered: recMouse.containsMouse
    active: true

    RowLayout {
        spacing: 6

        Rectangle {
            width: 8
            height: 8
            radius: 4
            color: Theme.urgent

            SequentialAnimation on opacity {
                running: root.widgetVisible
                loops: Animation.Infinite
                NumberAnimation { from: 1.0; to: 0.25; duration: 700; easing.type: Easing.InOutSine }
                NumberAnimation { from: 0.25; to: 1.0; duration: 700; easing.type: Easing.InOutSine }
            }
        }

        Text {
            text: "󰑋"
            color: Theme.urgent
            font.family: Theme.fontFamily
            font.pixelSize: Theme.iconSize
            renderType: Text.NativeRendering
        }

        Text {
            text: RecordingService.duration || "00:00"
            textFormat: Text.PlainText
            color: Theme.urgent
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontSize
            font.weight: Font.DemiBold
            renderType: Text.NativeRendering
        }
    }

    MouseArea {
        id: recMouse
        anchors.fill: parent
        parent: root
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
        cursorShape: Qt.PointingHandCursor
        onPressed: mouse => {
            if (mouse.button === Qt.RightButton || mouse.button === Qt.MiddleButton) {
                if (root.shellState) root.shellState.closePopover(root.widgetId, root.screenName);
                RecordingService.stop();
            } else if (root.shellState) {
                root.shellState.togglePopover(root.widgetId, root.screenName, "recording");
            }
        }
    }

    AnchoredPopover {
        id: recPopover
        anchorItem: root
        visible: root.popoverOpen
        onDismissed: {
            if (root.shellState) root.shellState.closePopover(root.widgetId, root.screenName);
        }

        ColumnLayout {
            width: 280
            spacing: 10

            RowLayout {
                Layout.fillWidth: true

                Text {
                    Layout.fillWidth: true
                    text: "󰑋 Recording Active"
                    color: Theme.urgent
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize + 1
                    font.weight: Font.DemiBold
                }

                Text {
                    text: RecordingService.duration || "00:00"
                    textFormat: Text.PlainText
                    color: Theme.text
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize
                    font.weight: Font.DemiBold
                }
            }

            Rectangle {
                Layout.fillWidth: true
                implicitHeight: infoCol.implicitHeight + 16
                radius: Theme.radius - 2
                color: Theme.surfaceElevated

                ColumnLayout {
                    id: infoCol
                    anchors.fill: parent
                    anchors.margins: 8
                    spacing: 4

                    Text {
                        Layout.fillWidth: true
                        text: "Audio: " + (RecordingService.audioMode || "No Audio")
                        textFormat: Text.PlainText
                        color: Theme.text
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 2
                    }

                    Text {
                        Layout.fillWidth: true
                        visible: RecordingService.outputFile.length > 0
                        text: RecordingService.outputFile
                        textFormat: Text.PlainText
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 3
                        elide: Text.ElideMiddle
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 32
                radius: Theme.radius - 2
                color: stopMouse.containsMouse ? Theme.danger : Theme.urgent

                Text {
                    anchors.centerIn: parent
                    text: RecordingService.busy ? "Stopping…" : "󰓛 Stop & Save"
                    color: Theme.accentForeground
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize - 1
                    font.weight: Font.DemiBold
                }

                MouseArea {
                    id: stopMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: !RecordingService.busy
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (root.shellState) root.shellState.closePopover(root.widgetId, root.screenName);
                        RecordingService.stop();
                    }
                }
            }
        }
    }
}
