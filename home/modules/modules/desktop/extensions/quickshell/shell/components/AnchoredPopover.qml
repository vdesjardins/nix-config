import QtQuick
import Quickshell
import "../services"

PopupWindow {
    id: root

    property var anchorItem: null
    property bool isTopBar: Manifest.barPosition === "top"
    property int cardPadding: 14
    default property alias cardContent: bodyContainer.data

    signal dismissed()

    visible: false
    color: "transparent"
    grabFocus: true

    onClosed: root.dismissed()
    Component.onDestruction: {
        if (visible) root.dismissed();
    }

    implicitWidth: card.implicitWidth + 16
    implicitHeight: card.implicitHeight + 16

    // qmllint disable missing-property unresolved-type
    anchor.item: root.anchorItem
    anchor.edges: root.isTopBar ? Edges.Bottom : Edges.Top
    anchor.gravity: root.isTopBar ? Edges.Bottom : Edges.Top
    anchor.margins.top: root.isTopBar ? 8 : 0
    anchor.margins.bottom: root.isTopBar ? 0 : 8
    anchor.adjustment: PopupAdjustment.Slide
    // qmllint enable missing-property unresolved-type

    Rectangle {
        id: card
        anchors.centerIn: parent
        implicitWidth: bodyContainer.implicitWidth + root.cardPadding * 2
        implicitHeight: bodyContainer.implicitHeight + root.cardPadding * 2

        radius: Theme.radius + 2
        color: Theme.surface
        border.width: 1
        border.color: Theme.border

        opacity: root.visible ? 1.0 : 0.0
        scale: root.visible ? 1.0 : 0.96

        Behavior on opacity {
            NumberAnimation { duration: 130; easing.type: Easing.OutCubic }
        }

        Behavior on scale {
            NumberAnimation { duration: 130; easing.type: Easing.OutCubic }
        }

        FocusScope {
            id: keyScope
            anchors.fill: parent
            focus: root.visible

            Keys.onEscapePressed: root.dismissed()
        }

        Item {
            id: bodyContainer
            anchors.centerIn: parent
            implicitWidth: childrenRect.width
            implicitHeight: childrenRect.height
            width: implicitWidth
            height: implicitHeight
        }
    }
}
