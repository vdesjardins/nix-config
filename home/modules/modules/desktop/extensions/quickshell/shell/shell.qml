//@ pragma UseQApplication

import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "./services"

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
            osdIcon = icon || "󰕾";
            osdLabel = label || "";
            osdValue = value;
            osdVisible = true;
            osdHideTimer.restart();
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
                pipewireReady: Manifest.hasComponent("audio") ? AudioService.ready : false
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

    PanelWindow {
        id: osdOverlay
        visible: shellStateObj.osdVisible
        color: "transparent"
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
