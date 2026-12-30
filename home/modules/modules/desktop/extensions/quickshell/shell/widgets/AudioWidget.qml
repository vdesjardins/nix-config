import QtQuick
import QtQuick.Layouts
import "../components"
import "../services"

IslandPill {
    id: root

    property var widgetConfig: ({})
    property string screenName: ""
    property var shellState: null

    readonly property var settings: (widgetConfig && widgetConfig.settings) ? widgetConfig.settings : ({})
    readonly property real step: Number(settings.step || 0.05)
    readonly property real maxVolume: Number(settings.maxVolume || 1.5)
    readonly property bool popoverOpen: Boolean(
        shellState && shellState.activePopoverId === "audio" && shellState.activePopoverScreen === root.screenName
    )

    hovered: audioMouse.containsMouse
    active: popoverOpen

    RowLayout {
        spacing: 8

        RowLayout {
            spacing: 4

            Text {
                text: AudioService.sinkIcon
                color: AudioService.sinkMuted ? Theme.danger : Theme.warning
                font.family: Theme.fontFamily
                font.pixelSize: Theme.iconSize
                renderType: Text.NativeRendering
            }

            Text {
                text: AudioService.hasSink ? (Math.round(AudioService.sinkVolume * 100) + "%") : "--"
                color: AudioService.sinkMuted ? Theme.danger : Theme.warning
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSize
                renderType: Text.NativeRendering
            }
        }

        Text {
            visible: AudioService.hasSource
            text: AudioService.sourceIcon
            color: AudioService.sourceMuted ? Theme.danger : Theme.accentSecondary
            font.family: Theme.fontFamily
            font.pixelSize: Theme.iconSize - 1
            renderType: Text.NativeRendering
        }
    }

    MouseArea {
        id: audioMouse
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
        cursorShape: Qt.PointingHandCursor

        onClicked: mouse => {
            if (mouse.button === Qt.LeftButton) {
                if (root.shellState) {
                    root.shellState.togglePopover("audio", root.screenName);
                }
            } else if (mouse.button === Qt.MiddleButton) {
                AudioService.toggleSinkMute();
            } else if (mouse.button === Qt.RightButton) {
                AudioService.toggleSourceMute();
            }
        }

        onWheel: wheel => {
            const delta = wheel.angleDelta.y > 0 ? root.step : -root.step;
            AudioService.stepSinkVolume(delta, root.maxVolume);
        }
    }

    AnchoredPopover {
        id: audioPopover
        anchorItem: root
        visible: root.popoverOpen
        onDismissed: {
            if (root.shellState) root.shellState.closePopovers();
        }

        ColumnLayout {
            width: 300
            spacing: 12

            RowLayout {
                Layout.fillWidth: true

                Text {
                    text: "Audio (PipeWire)"
                    color: Theme.text
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize + 1
                    font.weight: Font.DemiBold
                }

                Item { Layout.fillWidth: true }

                Text {
                    text: AudioService.ready ? "ready" : "connecting"
                    color: AudioService.ready ? Theme.success : Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize - 2
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 6

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Rectangle {
                        implicitWidth: 28
                        implicitHeight: 28
                        radius: Theme.radius - 3
                        color: sinkMuteMouse.containsMouse ? Theme.surfaceHover : Theme.surfaceElevated

                        Text {
                            anchors.centerIn: parent
                            text: AudioService.sinkIcon
                            color: AudioService.sinkMuted ? Theme.danger : Theme.warning
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.iconSize
                        }

                        MouseArea {
                            id: sinkMuteMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: AudioService.toggleSinkMute()
                        }
                    }

                    Text {
                        Layout.fillWidth: true
                        text: AudioService.sinkName
                        color: Theme.text
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                        elide: Text.ElideRight
                    }

                    Text {
                        text: Math.round(AudioService.sinkVolume * 100) + "%"
                        color: AudioService.sinkMuted ? Theme.danger : Theme.accentSecondary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                    }
                }

                Rectangle {
                    id: sinkTrack
                    Layout.fillWidth: true
                    Layout.preferredHeight: 10
                    radius: 5
                    color: Theme.surfaceElevated

                    Rectangle {
                        height: parent.height
                        radius: parent.radius
                        color: AudioService.sinkMuted ? Theme.danger : Theme.accent
                        width: Math.max(0, Math.min(parent.width, parent.width * (AudioService.sinkVolume / root.maxVolume)))

                        Behavior on width {
                            NumberAnimation { duration: 90; easing.type: Easing.OutCubic }
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onPressed: mouse => updateSink(mouse.x)
                        onPositionChanged: mouse => {
                            if (pressed) updateSink(mouse.x);
                        }

                        function updateSink(xPos: real): void {
                            if (sinkTrack.width <= 0) return;
                            const ratio = Math.max(0, Math.min(1, xPos / sinkTrack.width));
                            AudioService.setSinkVolume(ratio * root.maxVolume, root.maxVolume);
                        }
                    }
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                visible: AudioService.hasSource
                spacing: 6

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Rectangle {
                        implicitWidth: 28
                        implicitHeight: 28
                        radius: Theme.radius - 3
                        color: sourceMuteMouse.containsMouse ? Theme.surfaceHover : Theme.surfaceElevated

                        Text {
                            anchors.centerIn: parent
                            text: AudioService.sourceIcon
                            color: AudioService.sourceMuted ? Theme.danger : Theme.accentSecondary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.iconSize
                        }

                        MouseArea {
                            id: sourceMuteMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: AudioService.toggleSourceMute()
                        }
                    }

                    Text {
                        Layout.fillWidth: true
                        text: AudioService.sourceName
                        color: Theme.text
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                        elide: Text.ElideRight
                    }

                    Text {
                        text: Math.round(AudioService.sourceVolume * 100) + "%"
                        color: AudioService.sourceMuted ? Theme.danger : Theme.accentSecondary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                    }
                }

                Rectangle {
                    id: sourceTrack
                    Layout.fillWidth: true
                    Layout.preferredHeight: 10
                    radius: 5
                    color: Theme.surfaceElevated

                    Rectangle {
                        height: parent.height
                        radius: parent.radius
                        color: AudioService.sourceMuted ? Theme.danger : Theme.accentSecondary
                        width: Math.max(0, Math.min(parent.width, parent.width * (AudioService.sourceVolume / root.maxVolume)))

                        Behavior on width {
                            NumberAnimation { duration: 90; easing.type: Easing.OutCubic }
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onPressed: mouse => updateSource(mouse.x)
                        onPositionChanged: mouse => {
                            if (pressed) updateSource(mouse.x);
                        }

                        function updateSource(xPos: real): void {
                            if (sourceTrack.width <= 0) return;
                            const ratio = Math.max(0, Math.min(1, xPos / sourceTrack.width));
                            AudioService.setSourceVolume(ratio * root.maxVolume, root.maxVolume);
                        }
                    }
                }
            }
        }
    }
}
