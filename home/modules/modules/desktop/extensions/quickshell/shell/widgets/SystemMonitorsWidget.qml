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

    readonly property string widgetId: (widgetConfig && widgetConfig.id) ? String(widgetConfig.id) : "system-monitors"
    readonly property var settings: (widgetConfig && widgetConfig.settings) ? widgetConfig.settings : ({})
    readonly property bool showCpu: settings.showCpu !== false
    readonly property bool showMemory: settings.showMemory !== false
    readonly property bool showDisk: settings.showDisk !== false
    readonly property bool showTemperature: settings.showTemperature !== false
    readonly property int tempCriticalThreshold: Number(settings.tempCriticalThreshold || 80)
    readonly property bool tempCritical: SystemService.tempAvailable && SystemService.tempCelsius >= tempCriticalThreshold
    readonly property bool popoverOpen: Boolean(
        shellState && shellState.activePopoverId === root.widgetId && shellState.activePopoverScreen === root.screenName
    )

    readonly property string btopCpuCmd: Quickshell.env("QUICKSHELL_BTOP_CPU_CMD") || ""
    readonly property string btopMemCmd: Quickshell.env("QUICKSHELL_BTOP_MEM_CMD") || ""
    readonly property string fileManagerCmd: Quickshell.env("QUICKSHELL_FILE_MANAGER_CMD") || ""

    hovered: cpuMouse.containsMouse || memMouse.containsMouse || diskMouse.containsMouse || tempMouse.containsMouse
    active: popoverOpen

    RowLayout {
        spacing: 10

        Item {
            visible: root.showCpu
            implicitWidth: cpuRow.implicitWidth
            implicitHeight: cpuRow.implicitHeight

            RowLayout {
                id: cpuRow
                spacing: 4

                Text {
                    text: SystemService.cpuPercent + "%"
                    color: SystemService.cpuPercent >= 85 ? Theme.danger : Theme.text
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize
                    renderType: Text.NativeRendering
                }

                Text {
                    text: ""
                    color: SystemService.cpuPercent >= 85 ? Theme.danger : Theme.accent
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.iconSize - 2
                    renderType: Text.NativeRendering
                }
            }

            MouseArea {
                id: cpuMouse
                anchors.fill: parent
                anchors.topMargin: (parent.height - root.height) / 2
                anchors.bottomMargin: (parent.height - root.height) / 2
                anchors.leftMargin: -root.horizontalPadding
                anchors.rightMargin: -5
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                cursorShape: Qt.PointingHandCursor
                onPressed: mouse => {
                    if (mouse.button === Qt.RightButton || root.btopCpuCmd.length === 0) {
                        if (root.shellState) root.shellState.togglePopover(root.widgetId, root.screenName, "system-monitors");
                    } else {
                        SystemService.launchCommand(root.btopCpuCmd);
                    }
                }
            }
        }

        Item {
            visible: root.showMemory
            implicitWidth: memRow.implicitWidth
            implicitHeight: memRow.implicitHeight

            RowLayout {
                id: memRow
                spacing: 4

                Text {
                    text: SystemService.memoryPercent + "%"
                    color: SystemService.memoryPercent >= 85 ? Theme.danger : Theme.text
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize
                    renderType: Text.NativeRendering
                }

                Text {
                    text: ""
                    color: SystemService.memoryPercent >= 85 ? Theme.danger : Theme.accentSecondary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.iconSize - 2
                    renderType: Text.NativeRendering
                }
            }

            MouseArea {
                id: memMouse
                anchors.fill: parent
                anchors.topMargin: (parent.height - root.height) / 2
                anchors.bottomMargin: (parent.height - root.height) / 2
                anchors.leftMargin: -5
                anchors.rightMargin: -5
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                cursorShape: Qt.PointingHandCursor
                onPressed: mouse => {
                    if (mouse.button === Qt.RightButton || root.btopMemCmd.length === 0) {
                        if (root.shellState) root.shellState.togglePopover(root.widgetId, root.screenName, "system-monitors");
                    } else {
                        SystemService.launchCommand(root.btopMemCmd);
                    }
                }
            }
        }

        Item {
            visible: root.showDisk
            implicitWidth: diskRow.implicitWidth
            implicitHeight: diskRow.implicitHeight

            RowLayout {
                id: diskRow
                spacing: 4

                Text {
                    text: SystemService.diskPercent + "%"
                    color: SystemService.diskPercent >= 90 ? Theme.danger : Theme.text
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize
                    renderType: Text.NativeRendering
                }

                Text {
                    text: ""
                    color: SystemService.diskPercent >= 90 ? Theme.danger : Theme.accentTertiary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.iconSize - 2
                    renderType: Text.NativeRendering
                }
            }

            MouseArea {
                id: diskMouse
                anchors.fill: parent
                anchors.topMargin: (parent.height - root.height) / 2
                anchors.bottomMargin: (parent.height - root.height) / 2
                anchors.leftMargin: -5
                anchors.rightMargin: -5
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                cursorShape: Qt.PointingHandCursor
                onPressed: mouse => {
                    if (mouse.button === Qt.RightButton || root.fileManagerCmd.length === 0) {
                        if (root.shellState) root.shellState.togglePopover(root.widgetId, root.screenName, "system-monitors");
                    } else {
                        SystemService.launchCommand(root.fileManagerCmd);
                    }
                }
            }
        }

        Item {
            visible: root.showTemperature && SystemService.tempAvailable
            implicitWidth: tempRow.implicitWidth
            implicitHeight: tempRow.implicitHeight

            RowLayout {
                id: tempRow
                spacing: 4

                Text {
                    text: SystemService.tempCelsius + "°C"
                    color: root.tempCritical ? Theme.danger : Theme.text
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize
                    renderType: Text.NativeRendering
                }

                Text {
                    text: SystemService.tempIconFor(SystemService.tempCelsius)
                    color: root.tempCritical ? Theme.danger : Theme.warning
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.iconSize - 2
                    renderType: Text.NativeRendering
                }
            }

            MouseArea {
                id: tempMouse
                anchors.fill: parent
                anchors.topMargin: (parent.height - root.height) / 2
                anchors.bottomMargin: (parent.height - root.height) / 2
                anchors.leftMargin: -5
                anchors.rightMargin: -root.horizontalPadding
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                cursorShape: Qt.PointingHandCursor
                onPressed: {
                    if (root.shellState) root.shellState.togglePopover(root.widgetId, root.screenName, "system-monitors");
                }
            }
        }
    }

    AnchoredPopover {
        id: monitorsPopover
        anchorItem: root
        visible: root.popoverOpen
        onDismissed: {
            if (root.shellState) root.shellState.closePopover(root.widgetId, root.screenName);
        }

        ColumnLayout {
            width: 280
            spacing: 10

            Text {
                text: "System Monitors"
                color: Theme.text
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSize + 1
                font.weight: Font.DemiBold
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 6

                RowLayout {
                    Layout.fillWidth: true
                    Text {
                        text: " CPU"
                        color: Theme.accent
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                    }
                    Item { Layout.fillWidth: true }
                    Text {
                        text: SystemService.cpuPercent + "%"
                        color: Theme.text
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    Text {
                        text: " Memory"
                        color: Theme.accentSecondary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                    }
                    Item { Layout.fillWidth: true }
                    Text {
                        text: SystemService.memoryUsedGiB.toFixed(1) + " / " + SystemService.memoryTotalGiB.toFixed(1) + " GiB (" + SystemService.memoryPercent + "%)"
                        color: Theme.text
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    Text {
                        text: " Disk (" + SystemService.diskPath + ")"
                        textFormat: Text.PlainText
                        color: Theme.accentTertiary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                    }
                    Item { Layout.fillWidth: true }
                    Text {
                        text: SystemService.diskUsedGiB.toFixed(1) + " / " + SystemService.diskTotalGiB.toFixed(1) + " GiB (" + SystemService.diskPercent + "%)"
                        color: Theme.text
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    visible: SystemService.tempAvailable
                    Text {
                        text: SystemService.tempIconFor(SystemService.tempCelsius) + " Temp"
                        color: root.tempCritical ? Theme.danger : Theme.warning
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                    }
                    Item { Layout.fillWidth: true }
                    Text {
                        text: SystemService.tempCelsius + "°C" + (SystemService.tempSensor.length > 0 ? (" (" + SystemService.tempSensor + ")") : "")
                        textFormat: Text.PlainText
                        color: root.tempCritical ? Theme.danger : Theme.text
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                        elide: Text.ElideRight
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                height: 1
                color: Theme.border
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 6

                Rectangle {
                    visible: root.btopCpuCmd.length > 0
                    Layout.fillWidth: true
                    implicitHeight: 28
                    radius: Theme.radius - 2
                    color: btopCpuBtn.containsMouse ? Theme.surfaceHover : Theme.surfaceElevated

                    Text {
                        anchors.centerIn: parent
                        text: "btop CPU"
                        color: Theme.text
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 2
                    }

                    MouseArea {
                        id: btopCpuBtn
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (root.shellState) root.shellState.closePopovers();
                            SystemService.launchCommand(root.btopCpuCmd);
                        }
                    }
                }

                Rectangle {
                    visible: root.btopMemCmd.length > 0
                    Layout.fillWidth: true
                    implicitHeight: 28
                    radius: Theme.radius - 2
                    color: btopMemBtn.containsMouse ? Theme.surfaceHover : Theme.surfaceElevated

                    Text {
                        anchors.centerIn: parent
                        text: "btop Mem"
                        color: Theme.text
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 2
                    }

                    MouseArea {
                        id: btopMemBtn
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (root.shellState) root.shellState.closePopovers();
                            SystemService.launchCommand(root.btopMemCmd);
                        }
                    }
                }

                Rectangle {
                    visible: root.fileManagerCmd.length > 0
                    Layout.fillWidth: true
                    implicitHeight: 28
                    radius: Theme.radius - 2
                    color: fmBtn.containsMouse ? Theme.surfaceHover : Theme.surfaceElevated

                    Text {
                        anchors.centerIn: parent
                        text: "Files"
                        color: Theme.text
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 2
                    }

                    MouseArea {
                        id: fmBtn
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (root.shellState) root.shellState.closePopovers();
                            SystemService.launchCommand(root.fileManagerCmd);
                        }
                    }
                }
            }
        }
    }
}
