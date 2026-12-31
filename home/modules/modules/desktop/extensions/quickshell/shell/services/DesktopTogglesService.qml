pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    readonly property bool active: Manifest.hasComponent("desktop-toggles")

    readonly property var widgetSettings: {
        const list = Manifest.widgetsByComponent("desktop-toggles");
        return (list.length > 0 && list[0].settings) ? list[0].settings : ({});
    }

    readonly property string command: {
        if (widgetSettings && widgetSettings.command) {
            return String(widgetSettings.command);
        }
        return "desktop-toggle";
    }

    property bool available: false
    property bool nightlight: false
    property int nightLightTemp: (widgetSettings && widgetSettings.nightLightTemp)
        ? Number(widgetSettings.nightLightTemp)
        : 4000
    property bool dnd: false
    property bool idle: false
    property bool zen: false
    property bool busy: false

    readonly property int activeCount: (nightlight ? 1 : 0) + (dnd ? 1 : 0) + (idle ? 1 : 0)

    function refresh(): void {
        if (!active || command.length === 0) return;
        if (!queryProc.running) {
            queryProc.command = [command, "json"];
            queryProc.running = true;
        }
    }

    function runAction(target: string, action: string): void {
        if (!active || command.length === 0 || actionProc.running) return;
        busy = true;
        actionProc.command = [command, target, action];
        actionProc.running = true;
    }

    function toggle(target: string): void {
        runAction(target, "toggle");
    }

    function set(target: string, enabled: bool): void {
        runAction(target, enabled ? "on" : "off");
    }

    onActiveChanged: {
        if (active) {
            refresh();
        } else {
            available = false;
            nightlight = false;
            dnd = false;
            idle = false;
            zen = false;
            busy = false;
        }
    }

    onCommandChanged: {
        if (active) refresh();
    }

    Process {
        id: queryProc
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                const raw = text.trim();
                if (!raw) return;
                try {
                    const data = JSON.parse(raw);
                    root.available = true;
                    root.nightlight = Boolean(data.nightlight);
                    if (data.nightLightTemp !== undefined) {
                        root.nightLightTemp = Number(data.nightLightTemp);
                    }
                    root.dnd = Boolean(data.dnd);
                    root.idle = Boolean(data.idle);
                    root.zen = Boolean(data.zen);
                } catch (err) {
                    root.available = false;
                }
            }
        }

        onExited: (code, _status) => {
            if (code !== 0) {
                root.available = false;
            }
        }
    }

    Process {
        id: actionProc
        running: false

        onExited: (_code, _status) => {
            root.busy = false;
            root.refresh();
        }
    }

    Timer {
        interval: 10000
        repeat: true
        running: root.active && root.command.length > 0
        triggeredOnStart: true
        onTriggered: root.refresh()
    }
}
