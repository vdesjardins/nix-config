import QtQuick
import Quickshell
import Quickshell.Wayland
import "../services"

PanelWindow {
    id: root

    readonly property bool wanted: NotificationService.popups.length > 0 && !NotificationService.centerOpen

    visible: false
    color: "transparent"
    aboveWindows: true
    exclusiveZone: 0

    anchors {
        bottom: true
        right: true
    }

    // qmllint disable missing-property
    margins {
        bottom: 10
        right: 10
    }
    // qmllint enable missing-property

    implicitWidth: 360
    // Cards that do not fit are cut off below; the newest is always on top.
    // qmllint disable missing-property
    readonly property real maxHeight: Math.max(1, (screen ? screen.height : 800) - Manifest.barHeight - 20)
    // qmllint enable missing-property
    implicitHeight: Math.max(1, column.fittingHeight)

    // Pick the focused output when the stack appears, not while it is on screen.
    function place(): void {
        visible = false;
        if (!wanted) return;
        screen = NotificationService.focusedScreen();
        visible = true;
    }

    onWantedChanged: place()

    // Unplugging the output closes the surface; map it again elsewhere.
    Connections {
        target: Quickshell

        function onScreensChanged(): void { Qt.callLater(root.place); }
    }

    // Set imperatively: the attached object does not exist off Wayland.
    // Overlay keeps the surface above fullscreen windows.
    Component.onCompleted: {
        // qmllint disable missing-property unqualified unresolved-type
        if (this.WlrLayershell) {
            this.WlrLayershell.layer = WlrLayer.Overlay;
            this.WlrLayershell.namespace = "quickshell-toasts";
        }
        // qmllint enable missing-property unqualified unresolved-type
    }

    Column {
        id: column
        width: parent.width
        spacing: 8

        // Height of the leading cards that fit on the output.
        readonly property real fittingHeight: {
            let height = 0;
            for (const card of children) {
                if (card.fits === true) height = Math.max(height, card.y + card.height);
            }
            return height;
        }

        Repeater {
            model: ScriptModel {
                values: NotificationService.popups.slice(0, NotificationService.toastLimit)
            }

            delegate: NotificationCard {
                id: toast
                required property var modelData

                readonly property bool fits: y === 0 || y + height <= root.maxHeight

                width: column.width
                entry: modelData
                onHoveredChanged: if (toast.modelData) toast.modelData.hovered = hovered
                onFitsChanged: toast.report()
                onYChanged: toast.report()
                Component.onCompleted: toast.report()
                Component.onDestruction: {
                    if (!toast.modelData) return;
                    toast.modelData.hovered = false;
                    toast.modelData.fits = false;
                    toast.modelData.toastY = -1;
                }

                function report(): void {
                    if (!toast.modelData) return;
                    toast.modelData.fits = toast.fits;
                    toast.modelData.toastY = toast.y;
                }
                onActivated: NotificationService.hideToast(toast.modelData)
                onCloseRequested: NotificationService.hideToast(toast.modelData)
            }
        }
    }
}
