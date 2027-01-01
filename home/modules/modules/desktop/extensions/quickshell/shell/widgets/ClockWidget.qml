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

    readonly property string widgetId: (widgetConfig && widgetConfig.id) ? String(widgetConfig.id) : "clock"
    readonly property var settings: (widgetConfig && widgetConfig.settings) ? widgetConfig.settings : ({})
    readonly property bool showSeconds: settings.showSeconds !== false
    readonly property bool showUtc: settings.showUtc !== false
    readonly property bool popoverOpen: Boolean(
        shellState && shellState.activePopoverId === root.widgetId && shellState.activePopoverScreen === root.screenName
    )

    property int calendarMonthOffset: 0

    hovered: clockMouse.containsMouse
    active: popoverOpen

    SystemClock {
        id: clock
        precision: SystemClock.Seconds
    }

    function pad2(n: int): string {
        return n < 10 ? "0" + n : String(n);
    }

    readonly property string dateText: "󰸗 " + Qt.formatDate(clock.date, "ddd d")
    readonly property string localTimeText: "󰅐 " + Qt.formatTime(clock.date, root.showSeconds ? "HH:mm:ss" : "HH:mm")
    readonly property string utcTimeText: "UTC " + pad2(clock.date.getUTCHours()) + ":" + pad2(clock.date.getUTCMinutes())

    // Key calendar computations on day-level values so delegates do not rebuild every second.
    readonly property int todayYear: clock.date.getFullYear()
    readonly property int todayMonth: clock.date.getMonth()
    readonly property int todayDay: clock.date.getDate()

    readonly property date viewedMonthDate: new Date(todayYear, todayMonth + root.calendarMonthOffset, 1)

    readonly property var calendarCells: {
        if (!root.popoverOpen) return [];
        const year = viewedMonthDate.getFullYear();
        const month = viewedMonthDate.getMonth();
        const firstDay = new Date(year, month, 1).getDay();
        const daysInMonth = new Date(year, month + 1, 0).getDate();
        const isCurrentMonth = root.todayYear === year && root.todayMonth === month;

        const cells = [];
        for (let i = 0; i < firstDay; i++) {
            cells.push({ label: "", isToday: false, inMonth: false });
        }
        for (let d = 1; d <= daysInMonth; d++) {
            cells.push({
                label: String(d),
                isToday: isCurrentMonth && d === root.todayDay,
                inMonth: true
            });
        }
        while (cells.length % 7 !== 0) {
            cells.push({ label: "", isToday: false, inMonth: false });
        }
        return cells;
    }

    onPopoverOpenChanged: {
        if (!popoverOpen) calendarMonthOffset = 0;
    }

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
        parent: root
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onPressed: {
            if (root.shellState) {
                root.shellState.togglePopover(root.widgetId, root.screenName, "clock");
            }
        }
    }

    AnchoredPopover {
        id: clockPopover
        anchorItem: root
        visible: root.popoverOpen
        onDismissed: {
            if (root.shellState) root.shellState.closePopover(root.widgetId, root.screenName);
        }

        ColumnLayout {
            width: 280
            spacing: 10

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 2

                Text {
                    text: Qt.formatDateTime(clock.date, "dddd, MMMM d yyyy")
                    color: Theme.text
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize + 1
                    font.weight: Font.DemiBold
                }

                Text {
                    text: Qt.formatTime(clock.date, "HH:mm:ss")
                        + "  •  "
                        + root.pad2(clock.date.getUTCHours()) + ":" + root.pad2(clock.date.getUTCMinutes()) + ":" + root.pad2(clock.date.getUTCSeconds()) + " UTC"
                    color: Theme.accentSecondary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize - 1
                }
            }

            Rectangle {
                Layout.fillWidth: true
                height: 1
                color: Theme.border
            }

            RowLayout {
                Layout.fillWidth: true

                Rectangle {
                    implicitWidth: 26
                    implicitHeight: 24
                    radius: Theme.radius - 3
                    color: prevMonthMouse.containsMouse ? Theme.surfaceHover : Theme.surfaceElevated

                    Text {
                        anchors.centerIn: parent
                        text: "‹"
                        color: Theme.text
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize
                    }

                    MouseArea {
                        id: prevMonthMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.calendarMonthOffset -= 1
                    }
                }

                Text {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    text: Qt.formatDate(root.viewedMonthDate, "MMMM yyyy")
                    color: Theme.text
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize
                    font.weight: Font.DemiBold

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.calendarMonthOffset = 0
                    }
                }

                Rectangle {
                    implicitWidth: 26
                    implicitHeight: 24
                    radius: Theme.radius - 3
                    color: nextMonthMouse.containsMouse ? Theme.surfaceHover : Theme.surfaceElevated

                    Text {
                        anchors.centerIn: parent
                        text: "›"
                        color: Theme.text
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize
                    }

                    MouseArea {
                        id: nextMonthMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.calendarMonthOffset += 1
                    }
                }
            }

            GridLayout {
                Layout.fillWidth: true
                columns: 7
                rowSpacing: 4
                columnSpacing: 4

                Repeater {
                    model: ["Su", "Mo", "Tu", "We", "Th", "Fr", "Sa"]

                    delegate: Text {
                        required property string modelData
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignHCenter
                        text: modelData
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 2
                    }
                }

                Repeater {
                    model: root.calendarCells

                    delegate: Rectangle {
                        required property var modelData
                        Layout.fillWidth: true
                        implicitHeight: 24
                        radius: Theme.radius - 4
                        color: modelData.isToday ? Theme.accent : "transparent"

                        Text {
                            anchors.centerIn: parent
                            text: modelData.label
                            color: modelData.isToday ? Theme.accentForeground : Theme.text
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSize - 2
                            font.weight: modelData.isToday ? Font.Bold : Font.Normal
                        }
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

                Repeater {
                    model: ["island", "glassy", "opaque"]

                    delegate: Rectangle {
                        id: styleChip
                        required property string modelData
                        readonly property bool selected: Theme.barStyle === modelData

                        Layout.fillWidth: true
                        implicitHeight: 26
                        radius: Theme.radius - 2
                        color: selected ? Theme.accent : (styleMouse.containsMouse ? Theme.surfaceHover : Theme.surfaceElevated)

                        Text {
                            anchors.centerIn: parent
                            text: styleChip.modelData
                            color: styleChip.selected ? Theme.accentForeground : Theme.text
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSize - 2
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

            Text {
                text: "Monitor: " + (root.screenName || "unknown") + "  •  Niri: " + (NiriService.connected ? "ok" : "off")
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSize - 2
            }
        }
    }
}
