import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import "../services"

PanelWindow {
    id: root

    screen: NotificationService.centerScreen
    visible: NotificationService.centerOpen
    color: "transparent"
    aboveWindows: true
    // Cover windows rather than pushing them aside.
    exclusiveZone: 0


    // Set imperatively: the attached object does not exist off Wayland.
    // Overlay keeps the surface above fullscreen windows.
    Component.onCompleted: {
        // qmllint disable missing-property unqualified unresolved-type
        if (this.WlrLayershell) {
            this.WlrLayershell.layer = WlrLayer.Overlay;
            this.WlrLayershell.namespace = "quickshell-notification-center";
        this.WlrLayershell.keyboardFocus = WlrKeyboardFocus.OnDemand;
        }
        // qmllint enable missing-property unqualified unresolved-type
    }

    // Grows from the bar, next to the bell.
    anchors {
        top: Manifest.barPosition === "top"
        bottom: Manifest.barPosition !== "top"
        right: true
    }

    // qmllint disable missing-property
    margins {
        top: 10
        bottom: 10
        right: 10
    }
    // qmllint enable missing-property

    implicitWidth: 390
    // qmllint disable missing-property
    readonly property real maxHeight: Math.round((screen ? screen.height : 800) / 3)
    // qmllint enable missing-property
    implicitHeight: Math.min(maxHeight, body.implicitHeight + body.anchors.margins * 2)

    component HeaderButton: Text {
        id: button
        signal triggered()

        color: buttonMouse.containsMouse ? Theme.accent : Theme.text
        font.family: Theme.fontFamily
        font.pixelSize: Theme.iconSize + 2

        MouseArea {
            id: buttonMouse
            anchors.fill: parent
            anchors.margins: -6
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: button.triggered()
        }
    }

    Rectangle {
        anchors.fill: parent
        radius: Theme.radius + 4
        color: Theme.background
        border.width: 1
        border.color: Theme.border
        focus: true

        Keys.onEscapePressed: NotificationService.centerOpen = false

        // Not a pop-up grab like AnchoredPopover: Niri refuses one without a
        // click, and the center also opens from a key binding. It reports an
        // outside click only by moving keyboard focus away.
        readonly property bool windowActive: Window.active
        onWindowActiveChanged: if (!windowActive) NotificationService.centerOpen = false

        ColumnLayout {
            id: body
            anchors.fill: parent
            anchors.margins: 14
            spacing: 10

            RowLayout {
                Layout.fillWidth: true
                spacing: 16

                Text {
                    Layout.fillWidth: true
                    text: "Notifications"
                    color: Theme.text
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize + 3
                    font.weight: Font.DemiBold
                }

                HeaderButton {
                    text: NotificationService.dnd ? "󰂛" : "󰂚"
                    onTriggered: NotificationService.setDnd(!NotificationService.dnd)
                }

                HeaderButton {
                    text: "󰎟"
                    onTriggered: NotificationService.clearAll()
                }

                HeaderButton {
                    text: "󰅖"
                    onTriggered: NotificationService.centerOpen = false
                }
            }

            // Transients are not history, but they must still be seen while this covers the toasts.
            Repeater {
                model: ScriptModel {
                    values: NotificationService.popups.filter(e => e.isTransient).slice(0, 3)
                }

                delegate: NotificationCard {
                    id: passing
                    required property var modelData

                    Layout.fillWidth: true
                    entry: modelData
                    onActivated: if (passing.modelData) passing.modelData.invokeDefault()
                    onCloseRequested: NotificationService.hideToast(passing.modelData)
                    Component.onCompleted: if (passing.modelData) passing.modelData.inDrawer = root.visible
                    Component.onDestruction: if (passing.modelData) passing.modelData.inDrawer = false
                }
            }

            Text {
                visible: list.count === 0
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                text: "No notifications"
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSize
            }

            ListView {
                id: list
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.preferredHeight: contentHeight
                visible: count > 0
                boundsBehavior: Flickable.StopAtBounds
                clip: true
                spacing: 8
                model: ScriptModel {
                    values: NotificationService.history
                }

                readonly property bool overflowing: contentHeight > height

                ScrollBar.vertical: ScrollBar {
                    id: scrollBar
                    policy: list.overflowing ? ScrollBar.AlwaysOn : ScrollBar.AlwaysOff
                    contentItem: Rectangle {
                        implicitWidth: 5
                        radius: width / 2
                        color: scrollBar.pressed ? Theme.accent : Theme.textMuted
                    }
                }

                delegate: NotificationCard {
                    id: card
                    required property var modelData

                    width: ListView.view.width - (list.overflowing ? scrollBar.width + 4 : 0)
                    entry: modelData
                    onActivated: if (card.modelData) card.modelData.invokeDefault()
                    onCloseRequested: NotificationService.dismiss(card.modelData)
                }
            }
        }
    }
}
