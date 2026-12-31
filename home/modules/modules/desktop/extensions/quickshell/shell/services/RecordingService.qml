pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    readonly property bool active: Manifest.hasComponent("recording")

    readonly property var widgetSettings: {
        const list = Manifest.widgetsByComponent("recording");
        return (list.length > 0 && list[0].settings) ? list[0].settings : ({});
    }

    readonly property string command: {
        if (widgetSettings && widgetSettings.command) {
            return String(widgetSettings.command);
        }
        return "screen-record-toggle";
    }

    property bool recording: false
    property int elapsed: 0
    property string duration: ""
    property string audioMode: ""
    property string outputFile: ""
    property bool busy: false

    function refresh(): void {
        if (!active || command.length === 0) return;
        if (!statusProc.running) {
            statusProc.command = [command, "status"];
            statusProc.running = true;
        }
    }

    function stop(): void {
        if (!active || command.length === 0 || stopProc.running) return;
        busy = true;
        stopProc.command = [command, "stop"];
        stopProc.running = true;
    }

    function start(audioModeArg: string): void {
        if (!active || command.length === 0) return;
        const args = (audioModeArg && audioModeArg.length > 0)
            ? [command, "start", audioModeArg]
            : [command, "start"];
        Quickshell.execDetached(args);
        delayedRefresh.restart();
    }

    onActiveChanged: {
        if (active) {
            refresh();
        } else {
            recording = false;
            elapsed = 0;
            duration = "";
            audioMode = "";
            outputFile = "";
            busy = false;
        }
    }

    onCommandChanged: {
        if (active) refresh();
    }

    Process {
        id: statusProc
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                const raw = text.trim();
                if (!raw) return;
                try {
                    const data = JSON.parse(raw);
                    const isRec = data.recording !== undefined
                        ? Boolean(data.recording)
                        : (String(data.class || "") === "recording");
                    root.recording = isRec;
                    root.elapsed = isRec ? Number(data.elapsed || 0) : 0;
                    root.duration = isRec ? String(data.duration || "") : "";
                    root.audioMode = isRec ? String(data.audioMode || "") : "";
                    root.outputFile = isRec ? String(data.outputFile || "") : "";
                } catch (err) {
                    root.recording = false;
                }
            }
        }
    }

    Process {
        id: stopProc
        running: false

        onExited: (_code, _status) => {
            root.busy = false;
            root.refresh();
        }
    }

    Timer {
        id: delayedRefresh
        interval: 1200
        repeat: false
        onTriggered: root.refresh()
    }

    Timer {
        interval: root.recording ? 1000 : 5000
        repeat: true
        running: root.active && root.command.length > 0
        triggeredOnStart: true
        onTriggered: root.refresh()
    }
}
