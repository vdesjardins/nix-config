import QtQuick
import QtQuick.Layouts
import Quickshell
import "../components"
import "../services"

IslandPill {
    id: root

    property var widgetConfig: ({})
    property string screenName: ""
    property var shellState: null

    readonly property string widgetId: (widgetConfig && widgetConfig.id) ? String(widgetConfig.id) : "audio"
    readonly property var settings: (widgetConfig && widgetConfig.settings) ? widgetConfig.settings : ({})
    readonly property real step: Number(settings.step || 0.05)
    readonly property real maxVolume: Number(settings.maxVolume || 1.5)
    readonly property string mixerCmd: Quickshell.env("QUICKSHELL_MIXER_CMD") || ""
    readonly property bool popoverOpen: Boolean(
        shellState && shellState.activePopoverId === root.widgetId && shellState.activePopoverScreen === root.screenName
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
        parent: root
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
        cursorShape: Qt.PointingHandCursor

        onPressed: mouse => {
            if (mouse.button === Qt.LeftButton) {
                if (root.shellState) {
                    root.shellState.togglePopover(root.widgetId, root.screenName, "audio");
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
            if (root.shellState) root.shellState.closePopover(root.widgetId, root.screenName);
        }

        ColumnLayout {
            width: 310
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

                Rectangle {
                    visible: root.mixerCmd.length > 0
                    implicitWidth: mixerBtnLabel.implicitWidth + 14
                    implicitHeight: 24
                    radius: Theme.radius - 2
                    color: mixerMouse.containsMouse ? Theme.surfaceHover : Theme.surfaceElevated

                    Text {
                        id: mixerBtnLabel
                        anchors.centerIn: parent
                        text: "Mixer"
                        color: Theme.accentSecondary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 2
                    }

                    MouseArea {
                        id: mixerMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (root.shellState) root.shellState.closePopovers();
                            SystemService.launchCommand(root.mixerCmd);
                        }
                    }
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
                        textFormat: Text.PlainText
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

                Slider {
                    Layout.fillWidth: true
                    from: 0
                    to: root.maxVolume
                    stepSize: root.step
                    value: AudioService.sinkVolume
                    interactive: AudioService.hasSink
                    fillColor: AudioService.sinkMuted ? Theme.danger : Theme.accent
                    onMoved: newValue => AudioService.setSinkVolume(newValue, root.maxVolume)
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6

                    Repeater {
                        model: [0.25, 0.5, 0.75, 1.0]

                        delegate: Rectangle {
                            id: volPreset
                            required property real modelData
                            readonly property bool activePreset: !AudioService.sinkMuted && Math.abs(AudioService.sinkVolume - modelData) <= 0.02

                            Layout.fillWidth: true
                            implicitHeight: 24
                            radius: Theme.radius - 3
                            color: activePreset ? Theme.accent : (presetMouse.containsMouse ? Theme.surfaceHover : Theme.surfaceElevated)

                            Text {
                                anchors.centerIn: parent
                                text: Math.round(volPreset.modelData * 100) + "%"
                                color: volPreset.activePreset ? Theme.accentForeground : Theme.text
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSize - 2
                            }

                            MouseArea {
                                id: presetMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: AudioService.setSinkVolume(volPreset.modelData, root.maxVolume)
                            }
                        }
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    visible: AudioService.sinks.length > 1
                    spacing: 3

                    Repeater {
                        model: AudioService.sinks

                        delegate: Rectangle {
                            id: sinkChoice
                            required property var modelData
                            readonly property bool isCurrent: AudioService.sink && modelData.id === AudioService.sink.id

                            Layout.fillWidth: true
                            implicitHeight: 24
                            radius: Theme.radius - 3
                            color: isCurrent ? Theme.surfaceHover : (sinkChoiceMouse.containsMouse ? Theme.surfaceElevated : "transparent")

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.leftMargin: 8
                                anchors.rightMargin: 8
                                text: (sinkChoice.isCurrent ? "✓ " : "  ") + AudioService.nodeLabel(sinkChoice.modelData)
                                textFormat: Text.PlainText
                                color: sinkChoice.isCurrent ? Theme.accent : Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSize - 2
                                elide: Text.ElideRight
                            }

                            MouseArea {
                                id: sinkChoiceMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: AudioService.setDefaultSink(sinkChoice.modelData)
                            }
                        }
                    }
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                visible: AudioService.hasSource
                spacing: 6

                Rectangle {
                    Layout.fillWidth: true
                    height: 1
                    color: Theme.border
                }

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
                        textFormat: Text.PlainText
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

                Slider {
                    Layout.fillWidth: true
                    from: 0
                    to: root.maxVolume
                    stepSize: root.step
                    value: AudioService.sourceVolume
                    interactive: AudioService.hasSource
                    fillColor: AudioService.sourceMuted ? Theme.danger : Theme.accentSecondary
                    onMoved: newValue => AudioService.setSourceVolume(newValue, root.maxVolume)
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    visible: AudioService.sources.length > 1
                    spacing: 3

                    Repeater {
                        model: AudioService.sources

                        delegate: Rectangle {
                            id: srcChoice
                            required property var modelData
                            readonly property bool isCurrent: AudioService.source && modelData.id === AudioService.source.id

                            Layout.fillWidth: true
                            implicitHeight: 24
                            radius: Theme.radius - 3
                            color: isCurrent ? Theme.surfaceHover : (srcChoiceMouse.containsMouse ? Theme.surfaceElevated : "transparent")

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.leftMargin: 8
                                anchors.rightMargin: 8
                                text: (srcChoice.isCurrent ? "✓ " : "  ") + AudioService.nodeLabel(srcChoice.modelData)
                                textFormat: Text.PlainText
                                color: srcChoice.isCurrent ? Theme.accentSecondary : Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSize - 2
                                elide: Text.ElideRight
                            }

                            MouseArea {
                                id: srcChoiceMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: AudioService.setDefaultSource(srcChoice.modelData)
                            }
                        }
                    }
                }
            }
        }
    }
}
