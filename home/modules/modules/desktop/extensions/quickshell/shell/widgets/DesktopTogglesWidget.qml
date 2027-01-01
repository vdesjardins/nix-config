import QtQuick
import QtQuick.Layouts
import "../components"
import "../services"

IslandPill {
    id: root

    property var widgetConfig: ({})
    property string screenName: ""
    property var shellState: null

    readonly property string widgetId: (widgetConfig && widgetConfig.id) ? String(widgetConfig.id) : "desktop-toggles"
    readonly property bool popoverOpen: Boolean(
        shellState && shellState.activePopoverId === root.widgetId && shellState.activePopoverScreen === root.screenName
    )
    readonly property bool anyActive: DesktopTogglesService.activeCount > 0

    hovered: togglesMouse.containsMouse
    active: popoverOpen || anyActive

    RowLayout {
        spacing: 6

        Text {
            visible: !root.anyActive
            text: "󰔡"
            color: Theme.textMuted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.iconSize
            renderType: Text.NativeRendering
        }

        Text {
            visible: DesktopTogglesService.nightlight
            text: "󰖔"
            color: Theme.warning
            font.family: Theme.fontFamily
            font.pixelSize: Theme.iconSize
            renderType: Text.NativeRendering
        }

        Text {
            visible: DesktopTogglesService.dnd
            text: "󰂛"
            color: Theme.danger
            font.family: Theme.fontFamily
            font.pixelSize: Theme.iconSize
            renderType: Text.NativeRendering
        }

        Text {
            visible: DesktopTogglesService.idle
            text: "󰅶"
            color: Theme.accentSecondary
            font.family: Theme.fontFamily
            font.pixelSize: Theme.iconSize
            renderType: Text.NativeRendering
        }
    }

    MouseArea {
        id: togglesMouse
        anchors.fill: parent
        parent: root
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        cursorShape: Qt.PointingHandCursor
        onPressed: mouse => {
            if (mouse.button === Qt.RightButton) {
                DesktopTogglesService.refresh();
            } else if (root.shellState) {
                DesktopTogglesService.refresh();
                root.shellState.togglePopover(root.widgetId, root.screenName, "desktop-toggles");
            }
        }
    }

    component ToggleTile: Rectangle {
        id: tile
        property string icon: ""
        property string title: ""
        property string subtitle: ""
        property bool activeState: false
        property color activeColor: Theme.accent
        signal triggered()

        Layout.fillWidth: true
        implicitHeight: 62
        radius: Theme.radius
        color: tile.activeState
            ? tile.activeColor
            : (tileMouse.containsMouse ? Theme.surfaceHover : Theme.surfaceElevated)
        border.width: 1
        border.color: tile.activeState ? tile.activeColor : Theme.border

        Behavior on color {
            ColorAnimation { duration: 120; easing.type: Easing.OutCubic }
        }

        RowLayout {
            anchors.fill: parent
            anchors.margins: 10
            spacing: 10

            Text {
                text: tile.icon
                color: tile.activeState ? Theme.accentForeground : tile.activeColor
                font.family: Theme.fontFamily
                font.pixelSize: Theme.iconSize + 4
                renderType: Text.NativeRendering
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 2

                Text {
                    Layout.fillWidth: true
                    text: tile.title
                    textFormat: Text.PlainText
                    color: tile.activeState ? Theme.accentForeground : Theme.text
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize - 1
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                }

                Text {
                    Layout.fillWidth: true
                    text: tile.subtitle
                    textFormat: Text.PlainText
                    color: tile.activeState ? Theme.accentForeground : Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize - 3
                    elide: Text.ElideRight
                }
            }
        }

        MouseArea {
            id: tileMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: tile.triggered()
        }
    }

    AnchoredPopover {
        id: togglesPopover
        anchorItem: root
        visible: root.popoverOpen
        onDismissed: {
            if (root.shellState) root.shellState.closePopover(root.widgetId, root.screenName);
        }

        ColumnLayout {
            width: 324
            spacing: 12

            RowLayout {
                Layout.fillWidth: true

                Text {
                    Layout.fillWidth: true
                    text: "󰔡 Quick Settings"
                    color: Theme.text
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize + 1
                    font.weight: Font.DemiBold
                }

                Rectangle {
                    implicitWidth: badgeLabel.implicitWidth + 14
                    implicitHeight: 22
                    radius: 11
                    color: root.anyActive ? Theme.accent : Theme.surfaceElevated

                    Text {
                        id: badgeLabel
                        anchors.centerIn: parent
                        text: root.anyActive ? (DesktopTogglesService.activeCount + " active") : "All off"
                        color: root.anyActive ? Theme.accentForeground : Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 3
                        font.weight: Font.DemiBold
                    }
                }
            }

            GridLayout {
                Layout.fillWidth: true
                columns: 2
                rowSpacing: 8
                columnSpacing: 8

                ToggleTile {
                    icon: "󰖔"
                    title: "Night Light"
                    subtitle: DesktopTogglesService.nightlight
                        ? (DesktopTogglesService.nightLightTemp + "K")
                        : "Off"
                    activeState: DesktopTogglesService.nightlight
                    activeColor: Theme.warning
                    onTriggered: DesktopTogglesService.toggle("nightlight")
                }

                ToggleTile {
                    icon: DesktopTogglesService.dnd ? "󰂛" : "󰂚"
                    title: "Do Not Disturb"
                    subtitle: DesktopTogglesService.dnd ? "Paused" : "Active"
                    activeState: DesktopTogglesService.dnd
                    activeColor: Theme.danger
                    onTriggered: DesktopTogglesService.toggle("dnd")
                }

                ToggleTile {
                    icon: DesktopTogglesService.idle ? "󰅶" : "󰾪"
                    title: "Stay Awake"
                    subtitle: DesktopTogglesService.idle ? "Idle off" : "Normal"
                    activeState: DesktopTogglesService.idle
                    activeColor: Theme.accentSecondary
                    onTriggered: DesktopTogglesService.toggle("idle")
                }

                ToggleTile {
                    icon: "󰈉"
                    title: "Zen Mode"
                    subtitle: (root.shellState && root.shellState.zenMode) ? "Hidden" : "Hide bar"
                    activeState: Boolean(root.shellState && root.shellState.zenMode)
                    activeColor: Theme.accentTertiary
                    onTriggered: {
                        if (root.shellState) root.shellState.closePopover(root.widgetId, root.screenName);
                        DesktopTogglesService.toggle("zen");
                    }
                }
            }

            // Dynamic bar surface style switcher (island / glassy / opaque)
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 6

                Text {
                    text: "Bar Surface"
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize - 2
                    font.weight: Font.DemiBold
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6

                    Repeater {
                        model: [
                            { key: "island", label: "Island" },
                            { key: "glassy", label: "Glassy" },
                            { key: "opaque", label: "Opaque" }
                        ]

                        delegate: Rectangle {
                            required property var modelData
                            readonly property bool selected: Theme.barStyle === modelData.key
                            Layout.fillWidth: true
                            implicitHeight: 28
                            radius: Theme.radius - 2
                            color: selected
                                ? Theme.accent
                                : (styleMouse.containsMouse ? Theme.surfaceHover : Theme.surfaceElevated)
                            border.width: 1
                            border.color: selected ? Theme.accent : Theme.border

                            Text {
                                anchors.centerIn: parent
                                text: modelData.label
                                color: selected ? Theme.accentForeground : Theme.text
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSize - 2
                                font.weight: selected ? Font.DemiBold : Font.Normal
                            }

                            MouseArea {
                                id: styleMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: Theme.setStyle(modelData.key)
                            }
                        }
                    }
                }
            }

            // Optional screen recording quick controls when screen-recorder is registered
            ColumnLayout {
                Layout.fillWidth: true
                visible: Manifest.hasComponent("recording")
                spacing: 6

                Text {
                    text: RecordingService.recording
                        ? ("Screen Recording (" + RecordingService.duration + ")")
                        : "Screen Recording"
                    color: RecordingService.recording ? Theme.urgent : Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize - 2
                    font.weight: Font.DemiBold
                }

                Rectangle {
                    visible: RecordingService.recording
                    Layout.fillWidth: true
                    implicitHeight: 32
                    radius: Theme.radius - 2
                    color: stopRecMouse.containsMouse ? Theme.danger : Theme.urgent

                    Text {
                        anchors.centerIn: parent
                        text: "󰓛 Stop Recording"
                        color: Theme.accentForeground
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                        font.weight: Font.DemiBold
                    }

                    MouseArea {
                        id: stopRecMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            RecordingService.stop();
                            if (root.shellState) root.shellState.closePopover(root.widgetId, root.screenName);
                        }
                    }
                }

                RowLayout {
                    visible: !RecordingService.recording
                    Layout.fillWidth: true
                    spacing: 6

                    Repeater {
                        model: [
                            { mode: "no-audio", label: "󰑋 Video" },
                            { mode: "desktop", label: "󰕾 +Audio" },
                            { mode: "desktop-mic", label: "󰍬 +Mic" }
                        ]

                        delegate: Rectangle {
                            required property var modelData
                            Layout.fillWidth: true
                            implicitHeight: 28
                            radius: Theme.radius - 2
                            color: recStartMouse.containsMouse ? Theme.surfaceHover : Theme.surfaceElevated
                            border.width: 1
                            border.color: Theme.border

                            Text {
                                anchors.centerIn: parent
                                text: modelData.label
                                color: Theme.text
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSize - 2
                            }

                            MouseArea {
                                id: recStartMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    if (root.shellState) root.shellState.closePopover(root.widgetId, root.screenName);
                                    RecordingService.start(modelData.mode);
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
