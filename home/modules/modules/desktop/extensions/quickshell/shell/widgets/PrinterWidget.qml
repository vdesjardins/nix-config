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

    readonly property string widgetId: (widgetConfig && widgetConfig.id) ? String(widgetConfig.id) : "printer"
    readonly property string cupsOpenCmd: Quickshell.env("QUICKSHELL_CUPS_OPEN_CMD") || ""
    readonly property bool popoverOpen: Boolean(
        shellState && shellState.activePopoverId === root.widgetId && shellState.activePopoverScreen === root.screenName
    )

    readonly property color statusColor: {
        if (PrinterService.statusClass === "stopped" || PrinterService.statusClass === "unavailable") {
            return Theme.danger;
        }
        if (PrinterService.statusClass === "printing") return Theme.warning;
        if (PrinterService.statusClass === "pending") return Theme.accent;
        return Theme.text;
    }

    hovered: printerMouse.containsMouse
    active: popoverOpen

    RowLayout {
        spacing: 5

        Text {
            text: ""
            color: root.statusColor
            font.family: Theme.fontFamily
            font.pixelSize: Theme.iconSize - 1
            renderType: Text.NativeRendering
        }

        Text {
            text: PrinterService.text
            textFormat: Text.PlainText
            color: root.statusColor
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontSize
            renderType: Text.NativeRendering
        }
    }

    MouseArea {
        id: printerMouse
        anchors.fill: parent
        parent: root
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        cursorShape: Qt.PointingHandCursor
        onPressed: mouse => {
            if (mouse.button === Qt.RightButton) {
                PrinterService.refresh();
            } else if (root.shellState) {
                root.shellState.togglePopover(root.widgetId, root.screenName, "printer");
            }
        }
    }

    AnchoredPopover {
        id: printerPopover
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
                    text: " " + (PrinterService.printer || "Printer")
                    textFormat: Text.PlainText
                    color: Theme.text
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize + 1
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                }

                Text {
                    text: PrinterService.state
                    textFormat: Text.PlainText
                    color: root.statusColor
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize - 1
                }
            }

            Text {
                Layout.fillWidth: true
                visible: PrinterService.error.length > 0
                text: PrinterService.error
                textFormat: Text.PlainText
                color: Theme.danger
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSize - 2
                wrapMode: Text.WordWrap
            }

            Text {
                Layout.fillWidth: true
                visible: PrinterService.available && !PrinterService.accepting
                text: "Not accepting new jobs"
                color: Theme.warning
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSize - 2
            }

            Text {
                Layout.fillWidth: true
                visible: PrinterService.reasons.length > 0
                text: "Reasons: " + PrinterService.reasons.join(", ")
                textFormat: Text.PlainText
                color: Theme.warning
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSize - 2
                wrapMode: Text.WordWrap
            }

            Text {
                Layout.fillWidth: true
                visible: PrinterService.message.length > 0
                text: PrinterService.message
                textFormat: Text.PlainText
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSize - 2
                wrapMode: Text.WordWrap
            }

            ColumnLayout {
                Layout.fillWidth: true
                visible: PrinterService.available
                spacing: 4

                Text {
                    text: "Queued documents: " + PrinterService.jobCount
                    color: Theme.accentSecondary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize - 1
                }

                Flickable {
                    Layout.fillWidth: true
                    visible: PrinterService.jobs.length > 0
                    Layout.preferredHeight: Math.min(120, jobsColumn.implicitHeight)
                    contentWidth: width
                    contentHeight: jobsColumn.implicitHeight
                    clip: true

                    ColumnLayout {
                        id: jobsColumn
                        width: parent.width
                        spacing: 3

                        Repeater {
                            model: PrinterService.jobs

                            delegate: Text {
                                required property var modelData
                                Layout.fillWidth: true
                                text: "#" + modelData.id + ": " + modelData.title + " — " + modelData.state
                                textFormat: Text.PlainText
                                color: Theme.text
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSize - 2
                                elide: Text.ElideRight
                            }
                        }
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 6

                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: 28
                    radius: Theme.radius - 2
                    color: refreshMouse.containsMouse ? Theme.surfaceHover : Theme.surfaceElevated

                    Text {
                        anchors.centerIn: parent
                        text: "Refresh"
                        color: Theme.text
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 2
                    }

                    MouseArea {
                        id: refreshMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: PrinterService.refresh()
                    }
                }

                Rectangle {
                    visible: root.cupsOpenCmd.length > 0
                    Layout.fillWidth: true
                    implicitHeight: 28
                    radius: Theme.radius - 2
                    color: cupsMouse.containsMouse ? Theme.accentSecondary : Theme.accent

                    Text {
                        anchors.centerIn: parent
                        text: "Open CUPS Jobs"
                        color: Theme.accentForeground
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 2
                    }

                    MouseArea {
                        id: cupsMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (root.shellState) root.shellState.closePopover(root.widgetId, root.screenName);
                            SystemService.launchCommand(root.cupsOpenCmd);
                        }
                    }
                }
            }
        }
    }
}
