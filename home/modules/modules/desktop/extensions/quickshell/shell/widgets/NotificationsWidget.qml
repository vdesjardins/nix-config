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

    readonly property bool widgetVisible: NotificationService.available
    readonly property int count: NotificationService.history.length

    hovered: bellMouse.containsMouse
    active: NotificationService.centerOpen

    RowLayout {
        spacing: 5

        Text {
            text: NotificationService.dnd ? "󰂛" : "󰂚"
            color: NotificationService.dnd ? Theme.danger : (root.count > 0 ? Theme.accent : Theme.textMuted)
            font.family: Theme.fontFamily
            font.pixelSize: Theme.iconSize
            renderType: Text.NativeRendering
        }

        Text {
            visible: root.count > 0
            text: String(root.count)
            color: Theme.text
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontSize - 1
            renderType: Text.NativeRendering
        }
    }

    MouseArea {
        id: bellMouse
        anchors.fill: parent
        parent: root
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        cursorShape: Qt.PointingHandCursor
        // Not onPressed: Niri moves keyboard focus off the open Center on press,
        // and Qt then cancels the click.
        onPressed: mouse => {
            if (mouse.button === Qt.RightButton) {
                NotificationService.setDnd(!NotificationService.dnd);
                return;
            }
            if (root.shellState) root.shellState.closePopovers();
            // qmllint disable missing-property
            NotificationService.toggleCenter(root.QsWindow.window ? root.QsWindow.window.screen : null);
            // qmllint enable missing-property
        }
    }
}
