import QtQuick
import QtQuick.Layouts
import "../components"
import "../services"

IslandPill {
    id: root

    property var widgetConfig: ({})
    property string screenName: ""
    property var shellState: null

    readonly property string widgetId: (widgetConfig && widgetConfig.id) ? String(widgetConfig.id) : "network"
    readonly property var settings: (widgetConfig && widgetConfig.settings) ? widgetConfig.settings : ({})
    readonly property string manageCommand: String(settings.manageCommand || "")
    readonly property bool popoverOpen: Boolean(
        shellState && shellState.activePopoverId === root.widgetId && shellState.activePopoverScreen === root.screenName
    )

    hovered: netMouse.containsMouse
    active: popoverOpen

    RowLayout {
        spacing: 5

        Text {
            text: NetworkService.icon
            color: NetworkService.connected ? Theme.accentSecondary : Theme.danger
            font.family: Theme.fontFamily
            font.pixelSize: Theme.iconSize - 1
            renderType: Text.NativeRendering
        }

        Text {
            visible: NetworkService.connected && NetworkService.type === "wifi"
            text: NetworkService.signalStrength + "%"
            color: Theme.text
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontSize
            renderType: Text.NativeRendering
        }
    }

    MouseArea {
        id: netMouse
        anchors.fill: parent
        parent: root
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onPressed: {
            if (root.shellState) {
                root.shellState.togglePopover(root.widgetId, root.screenName, "network");
            }
        }
    }

    AnchoredPopover {
        id: networkPopover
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
                    text: NetworkService.icon + " Network"
                    color: Theme.text
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize + 1
                    font.weight: Font.DemiBold
                }

                Item { Layout.fillWidth: true }

                Rectangle {
                    visible: NetworkService.canToggleWifi
                    implicitWidth: wifiToggleLabel.implicitWidth + 14
                    implicitHeight: 24
                    radius: Theme.radius - 2
                    color: NetworkService.wifiEnabled ? Theme.accent : Theme.surfaceElevated

                    Text {
                        id: wifiToggleLabel
                        anchors.centerIn: parent
                        text: NetworkService.wifiEnabled ? "Wi-Fi On" : "Wi-Fi Off"
                        color: NetworkService.wifiEnabled ? Theme.accentForeground : Theme.text
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 2
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: NetworkService.toggleWifi()
                    }
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 4

                RowLayout {
                    Layout.fillWidth: true
                    Text {
                        text: "Status"
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                    }
                    Item { Layout.fillWidth: true }
                    Text {
                        text: NetworkService.connected
                            ? (NetworkService.type === "wifi" ? "Wi-Fi Connected" : "Ethernet Connected")
                            : "Disconnected"
                        color: NetworkService.connected ? Theme.success : Theme.danger
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    visible: NetworkService.essid.length > 0
                    Text {
                        text: "SSID"
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                    }
                    Item { Layout.fillWidth: true }
                    Text {
                        text: NetworkService.essid + " (" + NetworkService.signalStrength + "%)"
                        textFormat: Text.PlainText
                        color: Theme.text
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    visible: NetworkService.iface.length > 0
                    Text {
                        text: "Interface"
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                    }
                    Item { Layout.fillWidth: true }
                    Text {
                        text: NetworkService.iface
                        textFormat: Text.PlainText
                        color: Theme.text
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    visible: NetworkService.ipAddress.length > 0
                    Text {
                        text: "Address"
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                    }
                    Item { Layout.fillWidth: true }
                    Text {
                        text: NetworkService.ipAddress
                        textFormat: Text.PlainText
                        color: Theme.accentSecondary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                    }
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                visible: NetworkService.wifiNetworks.length > 0
                spacing: 4

                Rectangle {
                    Layout.fillWidth: true
                    height: 1
                    color: Theme.border
                }

                Text {
                    text: "Wi-Fi Networks"
                    color: Theme.accentSecondary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize - 1
                }

                Repeater {
                    model: NetworkService.wifiNetworks

                    delegate: Rectangle {
                        id: netRow
                        required property var modelData

                        Layout.fillWidth: true
                        implicitHeight: 28
                        radius: Theme.radius - 3
                        color: modelData.connected
                            ? Theme.surfaceHover
                            : (netRowMouse.containsMouse ? Theme.surfaceElevated : "transparent")

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 8
                            anchors.rightMargin: 8
                            spacing: 6

                            Text {
                                Layout.fillWidth: true
                                text: (netRow.modelData.connected ? "✓ " : "") + (netRow.modelData.name || "")
                                textFormat: Text.PlainText
                                color: netRow.modelData.connected ? Theme.accent : Theme.text
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSize - 2
                                elide: Text.ElideRight
                            }

                            Text {
                                text: Math.round((netRow.modelData.signalStrength <= 1 ? netRow.modelData.signalStrength * 100 : netRow.modelData.signalStrength)) + "%"
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSize - 2
                            }
                        }

                        MouseArea {
                            id: netRowMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (netRow.modelData.connected) {
                                    netRow.modelData.disconnect();
                                } else if (netRow.modelData.known) {
                                    netRow.modelData.connect();
                                } else if (root.manageCommand.length > 0) {
                                    if (root.shellState) root.shellState.closePopover(root.widgetId, root.screenName);
                                    SystemService.launchCommand(root.manageCommand);
                                } else {
                                    netRow.modelData.connect();
                                }
                            }
                        }
                    }
                }
            }

            Rectangle {
                visible: root.manageCommand.length > 0
                Layout.fillWidth: true
                implicitHeight: 28
                radius: Theme.radius - 2
                color: manageMouse.containsMouse ? Theme.surfaceHover : Theme.surfaceElevated

                Text {
                    anchors.centerIn: parent
                    text: "Manage Wi-Fi"
                    color: Theme.accentSecondary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize - 2
                }

                MouseArea {
                    id: manageMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (root.shellState) root.shellState.closePopover(root.widgetId, root.screenName);
                        SystemService.launchCommand(root.manageCommand);
                    }
                }
            }
        }
    }
}
