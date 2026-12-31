pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    readonly property bool widgetEnabled: Manifest.hasComponent("backlight")
    readonly property bool enabled: widgetEnabled || Manifest.osdEnabled

    property bool available: false
    property string device: ""
    property int percent: 0
    readonly property real brightness: Math.max(0, Math.min(1, percent / 100.0))

    property int _writeGeneration: 0
    property int _readGeneration: 0
    property int _queuedPercent: -1
    property bool _refreshPending: false

    readonly property string brightnessctlBin: {
        const envBin = Quickshell.env("QUICKSHELL_BRIGHTNESSCTL_BIN");
        return (envBin && envBin.length > 0) ? envBin : "brightnessctl";
    }

    readonly property string icon: {
        if (percent <= 25) return "󰃞";
        if (percent <= 60) return "󰃟";
        return "󰃠";
    }

    function refresh(): void {
        if (!enabled) return;
        if (writeProc.running) return;
        if (readProc.running) {
            // The value may change after this read started: read once more.
            root._refreshPending = true;
            return;
        }
        root._readGeneration = root._writeGeneration;
        // Use the same -e4 exponent on read and write so percentages round-trip consistently.
        readProc.command = root.device.length > 0
            ? [root.brightnessctlBin, "-m", "-e4", "-d", root.device, "info"]
            : [root.brightnessctlBin, "-m", "-e4", "-c", "backlight", "info"];
        readProc.running = true;
    }

    function _flushWrite(): void {
        if (root._queuedPercent < 0 || writeProc.running) return;
        const target = root._queuedPercent;
        root._queuedPercent = -1;
        writeProc.command = root.device.length > 0
            ? [root.brightnessctlBin, "-d", root.device, "-e4", "-n2", "set", target + "%"]
            : [root.brightnessctlBin, "-c", "backlight", "-e4", "-n2", "set", target + "%"];
        writeProc.running = true;
    }

    function setPercent(nextPercent: int): void {
        if (!available) return;
        const clamped = Math.max(1, Math.min(100, Math.round(nextPercent)));
        root._writeGeneration += 1;
        root.percent = clamped;
        root._queuedPercent = clamped;
        root._flushWrite();
    }

    function setBrightness(ratio: real): void {
        setPercent(Math.round(ratio * 100));
    }

    function stepBrightness(deltaPercent: int): void {
        setPercent(root.percent + deltaPercent);
    }

    Process {
        id: readProc
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                // Ignore stale readbacks that started before a newer user drag/write.
                if (root._readGeneration !== root._writeGeneration || writeProc.running) return;
                const line = text.trim().split("\n")[0] || "";
                // Format: device,class,current,percent%,max
                const parts = line.split(",");
                if (parts.length >= 5) {
                    const maxVal = parseInt(parts[4], 10);
                    const pctStr = parts[3].replace("%", "");
                    const pct = parseInt(pctStr, 10);
                    if (!isNaN(maxVal) && maxVal > 0 && !isNaN(pct)) {
                        root.device = parts[0];
                        root.percent = Math.max(0, Math.min(100, pct));
                        root.available = true;
                        return;
                    }
                }
                root.available = false;
                root.device = "";
            }
        }

        onExited: (code, _status) => {
            if (root._refreshPending) {
                root._refreshPending = false;
                Qt.callLater(root.refresh);
            }
            if (code !== 0 && root._readGeneration === root._writeGeneration) {
                root.available = false;
                root.device = "";
            }
        }
    }

    Process {
        id: writeProc
        running: false
        onExited: (_code, _status) => {
            if (root._queuedPercent >= 0) {
                root._flushWrite();
            } else {
                root.refresh();
            }
        }
    }

    Timer {
        interval: 3000
        repeat: true
        // The OSD alone relies on udev events instead of polling.
        running: root.widgetEnabled
        triggeredOnStart: true
        onTriggered: root.refresh()
    }
}
