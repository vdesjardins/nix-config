pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    readonly property bool active: Manifest.hasComponent("printer")
    readonly property string defaultPrinterName: {
        const list = Manifest.widgetsByComponent("printer");
        if (list.length > 0 && list[0].settings && list[0].settings.name) {
            return String(list[0].settings.name);
        }
        return "";
    }

    property bool available: false
    property string printer: ""
    property string state: "Unavailable"
    property string statusClass: "unavailable"
    property bool accepting: false
    property int jobCount: 0
    property var jobs: []
    property var reasons: []
    property string message: ""
    property string text: "--"
    property string error: ""

    readonly property string printerStatusCmd: {
        const envCmd = Quickshell.env("QUICKSHELL_PRINTER_STATUS_CMD");
        return (envCmd && envCmd.length > 0) ? envCmd : "";
    }

    function refresh(): void {
        if (!active || printerStatusCmd.length === 0) return;
        if (!queryProc.running) {
            queryProc.command = defaultPrinterName.length > 0
                ? [printerStatusCmd, defaultPrinterName]
                : [printerStatusCmd];
            queryProc.running = true;
        }
    }

    onActiveChanged: {
        if (active) {
            refresh();
        } else {
            available = false;
            statusClass = "unavailable";
            jobs = [];
            reasons = [];
            text = "--";
        }
    }

    onDefaultPrinterNameChanged: {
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
                    root.available = Boolean(data.available);
                    root.printer = String(data.printer || root.defaultPrinterName);
                    root.state = String(data.state || "Unknown");
                    root.statusClass = String(data.statusClass || "unavailable");
                    root.accepting = Boolean(data.accepting);
                    root.jobCount = Number(data.jobCount || 0);
                    root.jobs = Array.isArray(data.jobs) ? data.jobs : [];
                    root.reasons = Array.isArray(data.reasons) ? data.reasons : [];
                    root.message = String(data.message || "");
                    root.text = String(data.text || "--");
                    root.error = String(data.error || "");
                } catch (err) {
                    root.available = false;
                    root.statusClass = "unavailable";
                    root.text = "--";
                    root.error = "Invalid printer status output";
                }
            }
        }

        onExited: (code, _status) => {
            if (code !== 0) {
                root.available = false;
                root.statusClass = "unavailable";
                root.text = "--";
            }
        }
    }

    Timer {
        interval: 5000
        repeat: true
        running: root.active && root.printerStatusCmd.length > 0
        triggeredOnStart: true
        onTriggered: root.refresh()
    }
}
