pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    readonly property bool active: Manifest.hasComponent("ai-usage")

    readonly property var widgetSettings: {
        const list = Manifest.widgetsByComponent("ai-usage");
        return (list.length > 0 && list[0].settings) ? list[0].settings : ({});
    }

    readonly property int intervalMs: {
        const sec = (widgetSettings && widgetSettings.intervalSeconds)
            ? Number(widgetSettings.intervalSeconds)
            : 300;
        return Math.max(30, sec) * 1000;
    }

    readonly property string tuiCmd: {
        const envCmd = Quickshell.env("QUICKSHELL_AI_USAGE_TUI_CMD");
        return (envCmd && envCmd.length > 0) ? envCmd : "";
    }

    property bool available: false
    property bool loading: false
    property string text: "--"
    property string statusClass: "unavailable"
    property real maxUsedPercent: 0
    property string updated: ""
    property bool stale: false
    property bool cached: false
    property var periods: null
    property var quotas: []

    function buildCommand(cachedOnly: bool): var {
        const envCmd = Quickshell.env("QUICKSHELL_AI_USAGE_CMD");
        if (envCmd && envCmd.length > 0) {
            return cachedOnly ? [envCmd, "--cached-only"] : [envCmd];
        }
        const flag = cachedOnly ? " --cached-only" : "";
        return [
            "sh",
            "-c",
            "if [ -f \"$1\" ]; then exec python3 \"$1\"" + flag + "; else exec python3 \"$2\"" + flag + "; fi",
            "quickshell-ai-usage-fallback",
            Quickshell.shellPath("scripts/ai-usage.py"),
            Quickshell.shellPath("../scripts/ai-usage.py")
        ];
    }

    function applyPayload(raw: string): void {
        if (!raw || raw.trim().length === 0) return;
        try {
            const data = JSON.parse(raw);
            root.available = Boolean(data.available);
            root.text = String(data.text || "--");
            root.statusClass = String(data.statusClass || "unavailable");
            root.maxUsedPercent = Number(data.maxUsedPercent || 0);
            root.updated = String(data.updated || "");
            root.stale = Boolean(data.stale);
            root.cached = Boolean(data.cached);
            root.periods = (data.periods && typeof data.periods === "object") ? data.periods : null;
            root.quotas = Array.isArray(data.quotas) ? data.quotas : [];
        } catch (err) {
            // Keep prior data on parse error.
        }
    }

    function loadCached(): void {
        if (!active || cacheProc.running) return;
        cacheProc.command = buildCommand(true);
        cacheProc.running = true;
    }

    function refresh(): void {
        if (!active || liveProc.running) return;
        loading = true;
        liveProc.command = buildCommand(false);
        liveProc.running = true;
    }

    function openTui(): void {
        if (tuiCmd.length > 0) {
            SystemService.launchCommand(tuiCmd);
        }
    }

    onActiveChanged: {
        if (active) {
            loadCached();
            refresh();
        } else {
            available = false;
            loading = false;
            text = "--";
            statusClass = "unavailable";
            maxUsedPercent = 0;
            updated = "";
            stale = false;
            cached = false;
            periods = null;
            quotas = [];
        }
    }

    Process {
        id: cacheProc
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                if (!root.available) {
                    root.applyPayload(text);
                }
            }
        }
    }

    Process {
        id: liveProc
        running: false

        stdout: StdioCollector {
            onStreamFinished: root.applyPayload(text)
        }

        onExited: (_code, _status) => {
            root.loading = false;
        }
    }

    Timer {
        interval: root.intervalMs
        repeat: true
        running: root.active
        triggeredOnStart: false
        onTriggered: root.refresh()
    }
}
