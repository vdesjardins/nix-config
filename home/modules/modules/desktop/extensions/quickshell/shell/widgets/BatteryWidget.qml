import QtQuick
import QtQuick.Layouts
import Quickshell.Services.UPower
import "../components"
import "../services"

IslandPill {
    id: root

    property var widgetConfig: ({})
    property string screenName: ""
    property var shellState: null

    readonly property string widgetId: (widgetConfig && widgetConfig.id) ? String(widgetConfig.id) : "battery"
    readonly property var settings: (widgetConfig && widgetConfig.settings) ? widgetConfig.settings : ({})
    readonly property int warningThreshold: Number(settings.warningThreshold || 30)
    readonly property int criticalThreshold: Number(settings.criticalThreshold || 10)
    readonly property bool popoverOpen: Boolean(
        shellState && shellState.activePopoverId === root.widgetId && shellState.activePopoverScreen === root.screenName
    )

    readonly property color levelColor: {
        if (BatteryService.charging || BatteryService.fullyCharged) return Theme.success;
        if (BatteryService.percentage <= criticalThreshold) return Theme.danger;
        if (BatteryService.percentage <= warningThreshold) return Theme.warning;
        return Theme.text;
    }

    readonly property bool widgetVisible: BatteryService.hasBattery
    hovered: batMouse.containsMouse
    active: popoverOpen

    RowLayout {
        spacing: 5

        Text {
            text: BatteryService.percentage + "%"
            color: root.levelColor
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontSize
            renderType: Text.NativeRendering
        }

        Text {
            text: BatteryService.icon
            color: root.levelColor
            font.family: Theme.fontFamily
            font.pixelSize: Theme.iconSize - 1
            renderType: Text.NativeRendering
        }
    }

    MouseArea {
        id: batMouse
        anchors.fill: parent
        parent: root
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onPressed: {
            if (root.shellState) {
                root.shellState.togglePopover(root.widgetId, root.screenName, "battery");
            }
        }
    }

    AnchoredPopover {
        id: batteryPopover
        anchorItem: root
        visible: root.popoverOpen && BatteryService.hasBattery
        onDismissed: {
            if (root.shellState) root.shellState.closePopover(root.widgetId, root.screenName);
        }

        ColumnLayout {
            width: 260
            spacing: 10

            RowLayout {
                Layout.fillWidth: true

                Text {
                    text: BatteryService.icon + " Battery"
                    color: Theme.text
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize + 1
                    font.weight: Font.DemiBold
                }

                Item { Layout.fillWidth: true }

                Text {
                    text: BatteryService.percentage + "%"
                    color: root.levelColor
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize + 1
                    font.weight: Font.DemiBold
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 4

                RowLayout {
                    Layout.fillWidth: true
                    Text {
                        text: "State"
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                    }
                    Item { Layout.fillWidth: true }
                    Text {
                        text: BatteryService.stateLabel
                        color: Theme.text
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    visible: BatteryService.charging ? BatteryService.timeToFull > 0 : BatteryService.timeToEmpty > 0
                    Text {
                        text: BatteryService.charging ? "Time to full" : "Remaining"
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                    }
                    Item { Layout.fillWidth: true }
                    Text {
                        text: BatteryService.formatDuration(
                            BatteryService.charging ? BatteryService.timeToFull : BatteryService.timeToEmpty
                        )
                        color: Theme.accentSecondary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    visible: BatteryService.changeRate > 0
                    Text {
                        text: "Power draw"
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                    }
                    Item { Layout.fillWidth: true }
                    Text {
                        text: BatteryService.changeRate.toFixed(1) + " W"
                        color: Theme.text
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    visible: BatteryService.healthSupported
                    Text {
                        text: "Health"
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                    }
                    Item { Layout.fillWidth: true }
                    Text {
                        text: BatteryService.healthPercentage + "%"
                        color: Theme.text
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                    }
                }
            }

            Rectangle {
                visible: BatteryService.powerProfilesAvailable
                Layout.fillWidth: true
                height: 1
                color: Theme.border
            }

            Text {
                visible: BatteryService.powerProfilesAvailable
                text: "Power Profile"
                color: Theme.accentSecondary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSize - 1
            }

            RowLayout {
                visible: BatteryService.powerProfilesAvailable
                Layout.fillWidth: true
                spacing: 6

                Repeater {
                    model: BatteryService.hasPerformanceProfile
                        ? [PowerProfile.PowerSaver, PowerProfile.Balanced, PowerProfile.Performance]
                        : [PowerProfile.PowerSaver, PowerProfile.Balanced]

                    delegate: Rectangle {
                        id: profileChip
                        required property int modelData
                        readonly property bool selected: BatteryService.powerProfile === modelData

                        Layout.fillWidth: true
                        implicitHeight: 28
                        radius: Theme.radius - 2
                        color: selected ? Theme.accent : (profileMouse.containsMouse ? Theme.surfaceHover : Theme.surfaceElevated)

                        Text {
                            anchors.centerIn: parent
                            text: BatteryService.powerProfileLabel(profileChip.modelData)
                            color: profileChip.selected ? Theme.accentForeground : Theme.text
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSize - 2
                        }

                        MouseArea {
                            id: profileMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: BatteryService.setPowerProfile(profileChip.modelData)
                        }
                    }
                }
            }
        }
    }
}
