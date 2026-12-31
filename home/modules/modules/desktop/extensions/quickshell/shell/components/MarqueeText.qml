import QtQuick
import "../services"

Item {
    id: root

    property string text: ""
    property color color: Theme.text
    property string fontFamily: Theme.fontFamily
    property int fontSize: Theme.fontSize
    property int fontWeight: Font.Normal
    property int maxWidth: 220
    property bool paused: false
    property int gap: 36
    property real pixelsPerSecond: 38

    readonly property bool overflows: primaryLabel.implicitWidth > maxWidth
    readonly property real travelDistance: primaryLabel.implicitWidth + gap
    readonly property bool shouldAnimate: visible && overflows && !paused

    implicitWidth: Math.min(primaryLabel.implicitWidth, maxWidth)
    implicitHeight: primaryLabel.implicitHeight
    clip: true

    function resetScroll(): void {
        marqueeAnim.stop();
        scrollTrack.x = 0;
        if (root.shouldAnimate) {
            marqueeAnim.start();
        }
    }

    onTextChanged: resetScroll()
    onOverflowsChanged: {
        if (!overflows) {
            marqueeAnim.stop();
            scrollTrack.x = 0;
        }
    }

    Item {
        id: scrollTrack
        height: parent.height
        width: root.overflows ? (primaryLabel.implicitWidth * 2 + root.gap) : primaryLabel.implicitWidth
        x: 0

        Text {
            id: primaryLabel
            anchors.verticalCenter: parent.verticalCenter
            text: root.text
            textFormat: Text.PlainText
            color: root.color
            font.family: root.fontFamily
            font.pixelSize: root.fontSize
            font.weight: root.fontWeight
            renderType: Text.NativeRendering
        }

        Text {
            id: duplicateLabel
            visible: root.overflows
            x: primaryLabel.implicitWidth + root.gap
            anchors.verticalCenter: parent.verticalCenter
            text: root.text
            textFormat: Text.PlainText
            color: root.color
            font.family: root.fontFamily
            font.pixelSize: root.fontSize
            font.weight: root.fontWeight
            renderType: Text.NativeRendering
        }

        SequentialAnimation {
            id: marqueeAnim
            running: root.shouldAnimate
            loops: Animation.Infinite

            PauseAnimation { duration: 1400 }

            NumberAnimation {
                target: scrollTrack
                property: "x"
                from: 0
                to: -root.travelDistance
                duration: Math.max(1200, Math.round((root.travelDistance / Math.max(10, root.pixelsPerSecond)) * 1000))
                easing.type: Easing.Linear
            }

            PropertyAction {
                target: scrollTrack
                property: "x"
                value: 0
            }
        }
    }
}
