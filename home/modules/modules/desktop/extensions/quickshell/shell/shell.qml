//@ pragma UseQApplication

import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "./services"
import "./components"

ShellRoot {
    id: root

    settings.watchFiles: true

    QtObject {
        id: shellStateObj

        property bool zenMode: false
        property string activePopoverId: ""
        property string activePopoverScreen: ""
        property string activePopoverComponent: ""
        property var visibleWidgets: ({})

        function setWidgetVisible(screenName: string, widgetId: string, isVisible: bool): void {
            if (!widgetId) return;
            const key = (screenName || "default") + ":" + widgetId;
            const copy = Object.assign({}, visibleWidgets);
            if (isVisible) {
                copy[key] = true;
            } else {
                delete copy[key];
            }
            visibleWidgets = copy;
        }

        property bool osdVisible: false
        property string osdIcon: "󰕾"
        property string osdLabel: ""
        property real osdValue: -1
        property var osdScreen: null

        function syncPopoverServices(): void {
            if (Manifest.hasComponent("media")) {
                MediaService.positionTrackingActive = (activePopoverComponent === "media");
            }
            if (Manifest.hasComponent("network")) {
                NetworkService.setScanning(activePopoverComponent === "network");
            }
        }

        function togglePopover(id: string, screenName: string, componentName: string): void {
            if (activePopoverId === id && activePopoverScreen === screenName) {
                activePopoverId = "";
                activePopoverScreen = "";
                activePopoverComponent = "";
            } else {
                // Niri refuses a pop-up its grab while the center holds keyboard focus.
                NotificationService.centerOpen = false;
                activePopoverId = id;
                activePopoverScreen = screenName;
                activePopoverComponent = componentName || id;
            }
            syncPopoverServices();
        }

        function closePopover(id: string, screenName: string): void {
            if (activePopoverId === id && activePopoverScreen === screenName) {
                activePopoverId = "";
                activePopoverScreen = "";
                activePopoverComponent = "";
                syncPopoverServices();
            }
        }

        function closePopovers(): void {
            activePopoverId = "";
            activePopoverScreen = "";
            activePopoverComponent = "";
            syncPopoverServices();
        }

        function showOsd(icon: string, label: string, value: real): void {
            if (!Manifest.osdEnabled) return;
            if (!osdVisible) osdScreen = NotificationService.focusedScreen();
            osdIcon = icon || "󰕾";
            osdLabel = label || "";
            osdValue = value;
            osdVisible = true;
            osdHideTimer.restart();
        }
    }

    // An unplugged output takes the surface with it; the next request maps a new one.
    Connections {
        target: Quickshell

        function onScreensChanged(): void {
            if (shellStateObj.osdVisible && Quickshell.screens.indexOf(shellStateObj.osdScreen) === -1) {
                shellStateObj.osdVisible = false;
            }
        }
    }

    Timer {
        id: osdHideTimer
        interval: 1600
        repeat: false
        onTriggered: shellStateObj.osdVisible = false
    }

    IpcHandler {
        target: "shell"

        function toggleZen(): bool {
            shellStateObj.zenMode = !shellStateObj.zenMode;
            if (shellStateObj.zenMode) shellStateObj.closePopovers();
            return shellStateObj.zenMode;
        }

        function setZen(enabled: bool): bool {
            shellStateObj.zenMode = enabled;
            if (shellStateObj.zenMode) shellStateObj.closePopovers();
            return shellStateObj.zenMode;
        }

        function cycleStyle(): string {
            return Theme.cycleStyle();
        }

        function setStyle(styleName: string): bool {
            return Theme.setStyle(styleName);
        }

        function reloadTheme(): string {
            Theme.reload();
            return Theme.name;
        }

        function reloadManifest(): int {
            Manifest.reload();
            return (Manifest.widgets || []).length;
        }

        function togglePopover(id: string, screenName: string): void {
            const targetScreen = screenName && screenName.length > 0
                ? screenName
                : (Quickshell.screens.length > 0 ? Quickshell.screens[0].name : "");
            const entry = Manifest.widgetById(id);
            const comp = (entry && entry.component) ? String(entry.component) : id;
            shellStateObj.togglePopover(id, targetScreen, comp);
        }

        function status(): string {
            return JSON.stringify({
                zenMode: shellStateObj.zenMode,
                activePopover: shellStateObj.activePopoverId,
                style: Theme.barStyle,
                theme: Theme.name,
                barPosition: Manifest.barPosition,
                notificationsEnabled: Manifest.notificationsEnabled,
                widgetCount: (Manifest.widgets || []).length,
                visibleWidgets: Object.keys(shellStateObj.visibleWidgets || {}).sort(),
                niriConnected: NiriService.connected,
                workspaceCount: (NiriService.workspaces || []).length,
                windowCount: (NiriService.windows || []).length,
                mprisPlayers: Manifest.hasComponent("media") ? (MediaService.players || []).length : 0,
                pipewireReady: Manifest.hasComponent("audio") ? AudioService.ready : false,
                osdEnabled: Manifest.osdEnabled,
                osdVisible: shellStateObj.osdVisible,
                osdLabel: shellStateObj.osdLabel
            });
        }
    }

    IpcHandler {
        target: "osd"

        // Not "show": `qs ipc` parses that word as its own subcommand.
        function display(icon: string, label: string, value: real): void {
            shellStateObj.showOsd(icon, label, value);
        }

        function hide(): void {
            shellStateObj.osdVisible = false;
        }
    }

    IpcHandler {
        target: "notifications"

        // Prints "unavailable" when another daemon owns notifications, so callers can fall back.
        function dnd(action: string): string {
            if (!NotificationService.available) return "unavailable";
            if (action === "on" || action === "off") {
                NotificationService.setDnd(action === "on");
            } else if (action === "toggle") {
                NotificationService.setDnd(!NotificationService.dnd);
            }
            return NotificationService.dnd ? "on" : "off";
        }

        function dismissAll(): void {
            NotificationService.dismissToasts();
        }

        function recall(): void {
            NotificationService.recallLast();
        }

        function clear(): void {
            NotificationService.clearAll();
        }

        function toggleCenter(): bool {
            shellStateObj.closePopovers();
            return NotificationService.toggleCenter(null);
        }

        // "<queued toasts> <history entries>"
        function count(): string {
            return NotificationService.popups.length + " " + NotificationService.history.length;
        }

        function dump(): string {
            return JSON.stringify(NotificationService.entries.map(e => ({
                summary: e.summary,
                progress: e.progress,
                queued: e.position !== -1,
                shown: e.shown,
                top: e.toastY,
                inDrawer: e.inDrawer,
                closed: !e.source
            })));
        }
    }

    IpcHandler {
        target: "widgets"

        function refresh(widgetId: string): bool {
            const target = String(widgetId || "all");
            let handled = false;
            if (target === "desktop-toggles" || target === "all") {
                if (Manifest.hasComponent("desktop-toggles")) {
                    DesktopTogglesService.refresh();
                    handled = true;
                }
            }
            if (target === "recording" || target === "all") {
                if (Manifest.hasComponent("recording")) {
                    RecordingService.refresh();
                    handled = true;
                }
            }
            if (target === "ai-usage" || target === "all") {
                if (Manifest.hasComponent("ai-usage")) {
                    AiUsageService.refresh();
                    handled = true;
                }
            }
            if (target === "printer" || target === "all") {
                if (Manifest.hasComponent("printer")) {
                    PrinterService.refresh();
                    handled = true;
                }
            }
            return handled;
        }
    }

    Variants {
        model: Quickshell.screens

        delegate: Bar {
            shellState: shellStateObj
        }
    }

    LazyLoader {
        active: Manifest.osdEnabled

        OsdSources {
            shellState: shellStateObj
        }
    }

    LazyLoader {
        active: NotificationService.enabled

        Scope {
            NotificationToasts {}
            NotificationCenter {}
        }
    }

    PanelWindow {
        id: osdOverlay
        visible: shellStateObj.osdVisible
        screen: shellStateObj.osdScreen
        color: "transparent"
        // Click-through: the OSD never takes input.
        mask: Region {}

        // Set imperatively: the attached object does not exist off Wayland.
        // Overlay keeps the surface above fullscreen windows.
        Component.onCompleted: {
            // qmllint disable missing-property unqualified unresolved-type
            if (this.WlrLayershell) {
                this.WlrLayershell.layer = WlrLayer.Overlay;
                this.WlrLayershell.namespace = "quickshell-osd";
            }
            // qmllint enable missing-property unqualified unresolved-type
        }
        exclusionMode: ExclusionMode.Ignore
        aboveWindows: true

        anchors {
            bottom: true
        }

        // qmllint disable missing-property
        margins.bottom: Manifest.barHeight + 22
        // qmllint enable missing-property
        implicitWidth: osdCard.implicitWidth + 12
        implicitHeight: osdCard.implicitHeight + 12

        Rectangle {
            id: osdCard
            anchors.centerIn: parent
            implicitWidth: Math.max(200, osdRow.implicitWidth + 28)
            implicitHeight: 46
            radius: Theme.radius + 4
            color: Theme.surface
            border.width: 1
            border.color: Theme.accent

            RowLayout {
                id: osdRow
                anchors.centerIn: parent
                spacing: 10

                Text {
                    text: shellStateObj.osdIcon
                    color: Theme.accent
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.iconSize + 2
                }

                Text {
                    visible: shellStateObj.osdLabel.length > 0
                    text: shellStateObj.osdLabel
                    textFormat: Text.PlainText
                    color: Theme.text
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize
                }

                Rectangle {
                    visible: shellStateObj.osdValue >= 0
                    Layout.preferredWidth: 110
                    Layout.preferredHeight: 8
                    radius: 4
                    color: Theme.surfaceElevated

                    Rectangle {
                        height: parent.height
                        radius: parent.radius
                        color: Theme.accent
                        width: Math.max(0, Math.min(parent.width, parent.width * Math.max(0, Math.min(1, shellStateObj.osdValue))))

                        Behavior on width {
                            NumberAnimation { duration: 100; easing.type: Easing.OutCubic }
                        }
                    }
                }
            }
        }
    }
}
