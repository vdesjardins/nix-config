import QtQuick
import "../services"

Item {
    id: root

    property real value: 0
    property real from: 0
    property real to: 1
    property real stepSize: 0.05
    property bool interactive: true
    property color fillColor: Theme.accent
    property color trackColor: Theme.surfaceElevated
    property color handleColor: Theme.text
    property int trackHeight: 8
    property int handleSize: 14

    readonly property bool pressed: sliderMouse.pressed
    readonly property bool hovered: sliderMouse.containsMouse
    readonly property real normalized: {
        const span = to - from;
        if (span <= 0) return 0;
        return Math.max(0, Math.min(1, (value - from) / span));
    }

    signal dragStarted(real startValue)
    signal moved(real newValue)
    signal dragFinished(real finalValue)
    signal dragCanceled()

    implicitWidth: 160
    implicitHeight: Math.max(handleSize + 4, trackHeight + 8)

    function valueForX(xPos: real): real {
        const span = to - from;
        if (span <= 0 || track.width <= 0) return from;
        const ratio = Math.max(0, Math.min(1, xPos / track.width));
        return from + ratio * span;
    }

    Rectangle {
        id: track
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        height: root.trackHeight
        radius: height / 2
        color: root.trackColor

        Rectangle {
            id: fill
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: Math.max(0, Math.min(track.width, track.width * root.normalized))
            radius: track.radius
            color: root.fillColor

            Behavior on width {
                enabled: !root.pressed
                NumberAnimation { duration: 90; easing.type: Easing.OutCubic }
            }
        }
    }

    Rectangle {
        id: handle
        visible: root.interactive
        width: root.pressed ? root.handleSize + 2 : root.handleSize
        height: width
        radius: width / 2
        color: root.handleColor
        border.width: 2
        border.color: root.fillColor
        anchors.verticalCenter: track.verticalCenter
        x: Math.max(0, Math.min(root.width - width, root.width * root.normalized - width / 2))
        opacity: (root.hovered || root.pressed) ? 1.0 : 0.85

        Behavior on width {
            NumberAnimation { duration: 90; easing.type: Easing.OutCubic }
        }

        Behavior on opacity {
            NumberAnimation { duration: 120; easing.type: Easing.OutCubic }
        }
    }

    MouseArea {
        id: sliderMouse
        anchors.fill: parent
        enabled: root.interactive
        hoverEnabled: true
        cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor

        onPressed: mouse => {
            const next = root.valueForX(mouse.x);
            root.dragStarted(next);
            root.moved(next);
        }

        onPositionChanged: mouse => {
            if (pressed) {
                root.moved(root.valueForX(mouse.x));
            }
        }

        onReleased: mouse => {
            root.dragFinished(root.valueForX(mouse.x));
        }

        onCanceled: {
            root.dragCanceled();
        }

        onWheel: wheel => {
            const delta = wheel.angleDelta.y > 0 ? root.stepSize : -root.stepSize;
            const next = Math.max(root.from, Math.min(root.to, root.value + delta));
            root.dragStarted(next);
            root.moved(next);
            root.dragFinished(next);
        }
    }
}
