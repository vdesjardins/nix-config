pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    property string barPosition: "bottom"
    property string barStyle: "island"
    property int barHeight: 52
    property bool barExclusiveZone: true
    property bool notificationsEnabled: false
    property bool osdEnabled: false
    property bool loadedFromFile: false

    property var defaultWidgets: [
        {
            id: "workspaces",
            section: "left",
            order: 10,
            component: "workspaces",
            settings: {
                displayCondition: "keep-named",
                ignoreWorkspaces: ["scratchpad"],
                icons: {
                    "1": "󰋜",
                    "2": "",
                    "3": "",
                    "4": "",
                    "5": "",
                    "6": "",
                    "7": "",
                    "8": "",
                    "9": "",
                    "10": "",
                    "default": ""
                }
            }
        },
        {
            id: "active-window",
            section: "left",
            order: 20,
            component: "active-window",
            settings: { maxWidth: 260 }
        },
        {
            id: "system-monitors",
            section: "center",
            order: 10,
            component: "system-monitors",
            settings: {
                showCpu: true,
                showMemory: true,
                showDisk: true,
                showTemperature: true,
                tempCriticalThreshold: 80,
                diskPath: "/"
            }
        },
        {
            id: "tray",
            section: "center",
            order: 50,
            component: "tray",
            settings: { iconSize: 18, spacing: 8 }
        },
        {
            id: "gamemode",
            section: "center",
            order: 60,
            component: "gamemode",
            settings: {}
        },
        {
            id: "media",
            section: "right",
            order: 10,
            component: "media",
            settings: { maxWidth: 220, player: "", ignoredPlayers: [] }
        },
        {
            id: "audio",
            section: "right",
            order: 20,
            component: "audio",
            settings: { step: 0.05, maxVolume: 1.5 }
        },
        {
            id: "backlight",
            section: "right",
            order: 30,
            component: "backlight",
            settings: { step: 5 }
        },
        {
            id: "network",
            section: "right",
            order: 50,
            component: "network",
            settings: {}
        },
        {
            id: "battery",
            section: "right",
            order: 70,
            component: "battery",
            settings: { warningThreshold: 30, criticalThreshold: 10 }
        },
        {
            id: "clock",
            section: "right",
            order: 90,
            component: "clock",
            settings: { showSeconds: true, showUtc: true }
        }
    ]

    // Start empty so disabled backends are never instantiated before manifest.json resolves.
    property var widgets: []

    readonly property var leftWidgets: filterSection("left")
    readonly property var centerWidgets: filterSection("center")
    readonly property var rightWidgets: filterSection("right")

    readonly property string manifestPath: {
        const envPath = Quickshell.env("QUICKSHELL_MANIFEST_PATH");
        return envPath && envPath.length > 0 ? envPath : Quickshell.shellPath("manifest.json");
    }

    function filterSection(sectionName: string): var {
        return (widgets || []).filter(w => w.section === sectionName);
    }

    function widgetById(widgetId: string): var {
        return (widgets || []).find(w => w.id === widgetId) || null;
    }

    function widgetsByComponent(componentName: string): var {
        return (widgets || []).filter(w => w.component === componentName);
    }

    function hasComponent(componentName: string): bool {
        return widgetsByComponent(componentName).length > 0;
    }

    function applyDevOverrides(): void {
        const devPos = Quickshell.env("QUICKSHELL_DEV_POSITION");
        if (devPos === "top" || devPos === "bottom") {
            root.barPosition = devPos;
        }
        const devStyle = Quickshell.env("QUICKSHELL_DEV_STYLE");
        if (devStyle === "island" || devStyle === "glassy" || devStyle === "opaque") {
            root.barStyle = devStyle;
        }
        if (Quickshell.env("QUICKSHELL_DEV_NO_EXCLUSIVE") === "1") {
            root.barExclusiveZone = false;
        }
        Theme.setStyle(root.barStyle);
    }

    function reload(): void {
        manifestView.reload();
    }

    Component.onCompleted: applyDevOverrides()

    FileView {
        id: manifestView
        path: root.manifestPath
        preload: true
        watchChanges: true
        printErrors: false

        onLoaded: {
            try {
                const raw = manifestView.text();
                if (!raw || raw.trim().length === 0) {
                    root.osdEnabled = true;
                    root.widgets = root.defaultWidgets;
                    root.applyDevOverrides();
                    return;
                }
                const data = JSON.parse(raw);
                if (data.bar) {
                    if (data.bar.position === "top" || data.bar.position === "bottom") {
                        root.barPosition = data.bar.position;
                    }
                    if (data.bar.style === "island" || data.bar.style === "glassy" || data.bar.style === "opaque") {
                        root.barStyle = data.bar.style;
                    }
                    if (data.bar.height) {
                        root.barHeight = Number(data.bar.height);
                    }
                    if (data.bar.exclusiveZone !== undefined) {
                        root.barExclusiveZone = Boolean(data.bar.exclusiveZone);
                    }
                }
                if (data.notifications && data.notifications.enable !== undefined) {
                    root.notificationsEnabled = Boolean(data.notifications.enable);
                }
                root.osdEnabled = Boolean(data.osd && data.osd.enable);
                if (Array.isArray(data.widgets)) {
                    root.widgets = data.widgets;
                } else {
                    root.widgets = root.defaultWidgets;
                }
                root.loadedFromFile = true;
                root.applyDevOverrides();
            } catch (err) {
                console.warn("Manifest: failed to parse manifest.json:", err);
                root.widgets = root.defaultWidgets;
                root.applyDevOverrides();
            }
        }

        onLoadFailed: {
            root.loadedFromFile = false;
            root.osdEnabled = true;
            root.widgets = root.defaultWidgets;
            root.applyDevOverrides();
        }

        onFileChanged: manifestView.reload()
    }
}
