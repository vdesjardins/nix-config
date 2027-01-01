import QtQuick
import "../services"

// A widget's click area sets `parent: root` so the padding responds too, and acts
// on press: Niri moves keyboard focus off an open panel on press, and Qt then
// cancels an ordinary click.
Rectangle {
    id: root

    property bool hovered: false
    property bool active: false
    property int horizontalPadding: 10
    property int verticalPadding: 4
    default property alias content: contentItem.data

    implicitWidth: contentItem.childrenRect.width + horizontalPadding * 2
    implicitHeight: Math.max(Manifest.barHeight - 18, contentItem.childrenRect.height + verticalPadding * 2)

    radius: Theme.radius
    color: {
        if (active) return Theme.surfaceHover;
        if (hovered) return Theme.surfaceElevated;
        return Theme.pillBackground;
    }
    border.width: (hovered || active) ? 1 : Theme.pillBorderWidth
    border.color: active ? Theme.accent : Theme.border

    Behavior on color {
        ColorAnimation { duration: 140; easing.type: Easing.OutCubic }
    }

    Behavior on border.color {
        ColorAnimation { duration: 140; easing.type: Easing.OutCubic }
    }

    Item {
        id: contentItem
        anchors.centerIn: parent
        implicitWidth: childrenRect.width
        implicitHeight: childrenRect.height
        width: implicitWidth
        height: implicitHeight
    }
}
