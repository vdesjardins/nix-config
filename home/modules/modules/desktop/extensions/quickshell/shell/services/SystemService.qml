pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    readonly property bool statsEnabled: Manifest.hasComponent("system-monitors") || Manifest.hasComponent("network")
    readonly property bool gamemodeEnabled: Manifest.hasComponent("gamemode")

    readonly property string diskPath: {
        const list = Manifest.widgetsByComponent("system-monitors");
        if (list.length > 0 && list[0].settings && list[0].settings.diskPath) {
            return String(list[0].settings.diskPath);
        }
        return "/";
    }

    property int cpuPercent: 0
    property int memoryPercent: 0
    property real memoryUsedGiB: 0
    property real memoryTotalGiB: 0
    property int diskPercent: 0
    property real diskUsedGiB: 0
    property real diskTotalGiB: 0
    property int tempCelsius: 0
    property string tempSensor: ""
    property bool tempAvailable: false

    property bool netConnected: false
    property string netType: "disconnected"
    property string netIface: ""
    property string netIp: ""
    property int netCidr: 0
    property string netEssid: ""
    property int netSignal: 0
    property var netInterfaces: ({})

    property int gamemodeCount: 0
    readonly property bool gamemodeActive: gamemodeEnabled && gamemodeCount > 0
    property bool _restartingStats: false

    readonly property var statsCommand: {
        const envCmd = Quickshell.env("QUICKSHELL_SYSTEM_STATS_CMD");
        if (envCmd && envCmd.length > 0) {
            return [envCmd, "--interval", "2", "--disk-path", root.diskPath];
        }
        // Support both installed config layout (scripts/ inside config) and raw worktree (../scripts/).
        return [
            "sh",
            "-c",
            "if [ -f \"$1\" ]; then exec python3 \"$1\" --interval 2 --disk-path \"$3\"; else exec python3 \"$2\" --interval 2 --disk-path \"$3\"; fi",
            "quickshell-system-stats-fallback",
            Quickshell.shellPath("scripts/system-stats.py"),
            Quickshell.shellPath("../scripts/system-stats.py"),
            root.diskPath
        ];
    }

    readonly property string busctlBin: {
        const envBin = Quickshell.env("QUICKSHELL_BUSCTL_BIN");
        return (envBin && envBin.length > 0) ? envBin : "busctl";
    }

    onDiskPathChanged: {
        if (root.statsEnabled) {
            root._restartingStats = true;
            restartTimer.restart();
        }
    }

    onGamemodeEnabledChanged: {
        if (!gamemodeEnabled) {
            gamemodeCount = 0;
        }
    }

    function applySnapshot(line: string): void {
        if (!line || line.trim().length === 0) return;
        let data;
        try {
            data = JSON.parse(line);
        } catch (err) {
            return;
        }

        if (data.cpu && data.cpu.percent !== undefined) {
            root.cpuPercent = Number(data.cpu.percent);
        }
        if (data.memory) {
            if (data.memory.percent !== undefined) root.memoryPercent = Number(data.memory.percent);
            if (data.memory.usedGiB !== undefined) root.memoryUsedGiB = Number(data.memory.usedGiB);
            if (data.memory.totalGiB !== undefined) root.memoryTotalGiB = Number(data.memory.totalGiB);
        }
        if (data.disk) {
            if (data.disk.percent !== undefined) root.diskPercent = Number(data.disk.percent);
            if (data.disk.usedGiB !== undefined) root.diskUsedGiB = Number(data.disk.usedGiB);
            if (data.disk.totalGiB !== undefined) root.diskTotalGiB = Number(data.disk.totalGiB);
        }
        if (data.temperature) {
            root.tempAvailable = Boolean(data.temperature.available);
            if (data.temperature.celsius !== undefined) root.tempCelsius = Number(data.temperature.celsius);
            if (data.temperature.sensor !== undefined) root.tempSensor = String(data.temperature.sensor);
        }
        if (data.network) {
            root.netConnected = Boolean(data.network.connected);
            root.netType = String(data.network.type || "disconnected");
            root.netIface = String(data.network.iface || "");
            root.netIp = String(data.network.ip || "");
            root.netCidr = Number(data.network.cidr || 0);
            root.netEssid = String(data.network.essid || "");
            root.netSignal = Number(data.network.signal || 0);
            root.netInterfaces = (data.network.interfaces && typeof data.network.interfaces === "object")
                ? data.network.interfaces
                : ({});
        }
    }

    function tempIconFor(celsius: int): string {
        if (celsius >= 80) return "";
        if (celsius >= 65) return "";
        if (celsius >= 50) return "";
        if (celsius >= 35) return "";
        return "";
    }

    function launchCommand(cmd: var): void {
        if (Array.isArray(cmd) && cmd.length > 0) {
            Quickshell.execDetached(cmd);
        } else if (typeof cmd === "string" && cmd.length > 0) {
            Quickshell.execDetached([cmd]);
        }
    }

    Process {
        id: statsProc
        command: root.statsCommand
        running: root.statsEnabled && !root._restartingStats

        stdout: SplitParser {
            splitMarker: "\n"
            onRead: data => root.applySnapshot(data)
        }

        onExited: (_code, _status) => {
            if (root.statsEnabled && !root._restartingStats) {
                root._restartingStats = true;
                restartTimer.restart();
            }
        }
    }

    Timer {
        id: restartTimer
        interval: 2000
        repeat: false
        onTriggered: {
            root._restartingStats = false;
        }
    }

    Process {
        id: gamemodeProc
        command: [
            root.busctlBin,
            "--user",
            "--auto-start=no",
            "get-property",
            "com.feralinteractive.GameMode",
            "/com/feralinteractive/GameMode",
            "com.feralinteractive.GameMode",
            "ClientCount"
        ]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                const raw = text.trim();
                const parts = raw.split(/\s+/);
                if (parts.length >= 2) {
                    const count = parseInt(parts[1], 10);
                    root.gamemodeCount = isNaN(count) ? 0 : Math.max(0, count);
                } else {
                    root.gamemodeCount = 0;
                }
            }
        }

        onExited: (code, _status) => {
            if (code !== 0) {
                root.gamemodeCount = 0;
            }
        }
    }

    Timer {
        interval: 3000
        repeat: true
        running: root.gamemodeEnabled
        triggeredOnStart: true
        onTriggered: {
            if (!gamemodeProc.running) {
                gamemodeProc.running = true;
            }
        }
    }
}
