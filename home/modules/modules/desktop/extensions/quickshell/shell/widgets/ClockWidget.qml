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

    readonly property var settings: (widgetConfig && widgetConfig.settings) ? widgetConfig.settings : ({})
    readonly property bool showUtc: settings.showUtc !== false
    readonly property bool popoverOpen: Boolean(
        shellState && shellState.activePopoverId === "clock" && shellState.activePopoverScreen === root.screenName
    )

    hovered: clockMouse.containsMouse
    active: popoverOpen

    SystemClock {
        id: clock
        precision: SystemClock.Seconds
    }

    function pad2(n: int): string {
        return n < 10 ? "0" + n : String(n);
    }

    readonly property string dateText: Qt.formatDate(clock.date, "ddd MMM d")
    readonly property string localTimeText: Qt.formatTime(clock.date, "HH:mm")
    readonly property string utcTimeText: pad2(clock.date.getUTCHours()) + ":" + pad2(clock.date.getUTCMinutes()) + " UTC"

    RowLayout {
        spacing: 8

        Text {
            text: root.dateText
            color: Theme.accentSecondary
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontSize
            renderType: Text.NativeRendering
        }

        Text {
            text: root.localTimeText
            color: Theme.accentTertiary
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontSize
            font.weight: Font.DemiBold
            renderType: Text.NativeRendering
        }

        Text {
            visible: root.showUtc
            text: root.utcTimeText
            color: Theme.textMuted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontSize - 1
            renderType: Text.NativeRendering
        }
    }

    MouseArea {
        id: clockMouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: {
            if (root.shellState) {
                root.shellState.togglePopover("clock", root.screenName);
            }
        }
    }

    AnchoredPopover {
        id: clockPopover
        anchorItem: root
        visible: root.popoverOpen
        onDismissed: {
            if (root.shellState) root.shellState.closePopovers();
        }

        ColumnLayout {
            width: 280
            spacing: 10

            Text {
                text: Qt.formatDateTime(clock.date, "dddd, MMMM d yyyy")
                color: Theme.text
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSize + 1
                font.weight: Font.DemiBold
            }

            Text {
                text: "Monitor: " + (root.screenName || "unknown") + "  •  Theme: " + Theme.name
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSize - 2
            }

            Rectangle {
                Layout.fillWidth: true
                height: 1
                color: Theme.border
            }

            Text {
                text: "Prototype Surface Style"
                color: Theme.accentSecondary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSize - 1
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 6

                Repeater {
                    model: ["island", "glassy", "opaque"]

                    delegate: Rectangle {
                        id: styleChip
                        required property string modelData
                        readonly property bool selected: Theme.barStyle === modelData

                        Layout.fillWidth: true
                        implicitHeight: 28
                        radius: Theme.radius - 2
                        color: selected ? Theme.accent : (styleMouse.containsMouse ? Theme.surfaceHover : Theme.surfaceElevated)

                        Text {
                            anchors.centerIn: parent
                            text: styleChip.modelData
                            color: styleChip.selected ? Theme.onAccent : Theme.text
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSize - 1
                        }

                        MouseArea {
                            id: styleMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: Theme.setStyle(styleChip.modelData)
                        }
                    }
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 3

                Text {
                    text: "Niri IPC: " + (NiriService.connected ? ("connected (" + NiriService.workspaces.length + " ws, " + NiriService.windows.length + " win)") : "disconnected")
                    color: NiriService.connected ? Theme.success : Theme.danger
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize - 2
                }

                Text {
                    text: "MPRIS players: " + MediaService.players.length + "  •  PipeWire: " + (AudioService.ready ? "ready" : "pending")
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize - 2
                }

                Text {
                    text: "Notifications daemon: " + (Manifest.notificationsEnabled ? "enabled" : "disabled (Dunst-safe)")
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize - 2
                }
            }
        }
    }
}
