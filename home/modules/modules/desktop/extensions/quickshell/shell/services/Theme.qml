pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    property string name: "tokyo-night"
    property string fontFamily: "mononoki Nerd Font"
    property int fontSize: 14
    property int iconSize: 16
    property int radius: 10
    property int spacing: 8
    property string overrideFile: ""
    property string barStyle: "island"

    property color background: "#1a1b26"
    property color surface: "#24283b"
    property color surfaceElevated: "#292e42"
    property color surfaceHover: "#3b4261"
    property color border: "#3b4261"
    property color text: "#c0caf5"
    property color textMuted: "#565f89"
    property color accent: "#7aa2f7"
    property color accentSecondary: "#7dcfff"
    property color accentTertiary: "#bb9af7"
    property color success: "#9ece6a"
    property color warning: "#e0af68"
    property color danger: "#f7768e"
    property color urgent: "#db4b4b"
    property color accentForeground: "#1a1b26"

    readonly property real pillOpacity: {
        if (barStyle === "glassy") return 0.72;
        if (barStyle === "opaque") return 1.0;
        return 0.92;
    }

    readonly property color pillBackground: Qt.rgba(surface.r, surface.g, surface.b, pillOpacity)
    readonly property color barBackground: barStyle === "opaque"
        ? background
        : (barStyle === "glassy" ? Qt.rgba(background.r, background.g, background.b, 0.45) : "transparent")
    readonly property int pillBorderWidth: barStyle === "glassy" ? 1 : 0

    readonly property string baseThemePath: {
        const envPath = Quickshell.env("QUICKSHELL_THEME_PATH");
        return envPath && envPath.length > 0 ? envPath : Quickshell.shellPath("theme.json");
    }

    property var _baseData: ({})
    property var _overrideData: ({})

    function applyMerged(): void {
        const merged = Object.assign({}, _baseData || {}, _overrideData || {});
        const baseColors = (_baseData && _baseData.colors) ? _baseData.colors : {};
        const overrideColors = (_overrideData && _overrideData.colors) ? _overrideData.colors : {};
        const colors = Object.assign({}, baseColors, overrideColors);

        if (merged.name) root.name = String(merged.name);
        if (merged.fontFamily) root.fontFamily = String(merged.fontFamily);
        if (merged.fontSize) root.fontSize = Number(merged.fontSize);
        if (merged.iconSize) root.iconSize = Number(merged.iconSize);
        if (merged.radius !== undefined) root.radius = Number(merged.radius);
        if (merged.spacing !== undefined) root.spacing = Number(merged.spacing);
        if (merged.overrideFile && merged.overrideFile !== root.overrideFile) {
            root.overrideFile = String(merged.overrideFile);
        }

        if (colors.background) root.background = colors.background;
        if (colors.surface) root.surface = colors.surface;
        if (colors.surfaceElevated) root.surfaceElevated = colors.surfaceElevated;
        if (colors.surfaceHover) root.surfaceHover = colors.surfaceHover;
        if (colors.border) root.border = colors.border;
        if (colors.text) root.text = colors.text;
        if (colors.textMuted) root.textMuted = colors.textMuted;
        if (colors.accent) root.accent = colors.accent;
        if (colors.accentSecondary) root.accentSecondary = colors.accentSecondary;
        if (colors.accentTertiary) root.accentTertiary = colors.accentTertiary;
        if (colors.success) root.success = colors.success;
        if (colors.warning) root.warning = colors.warning;
        if (colors.danger) root.danger = colors.danger;
        if (colors.urgent) root.urgent = colors.urgent;
        if (colors.onAccent) root.accentForeground = colors.onAccent;
    }

    function reload(): void {
        baseView.reload();
        if (root.overrideFile.length > 0) {
            overrideView.reload();
        }
    }

    function cycleStyle(): string {
        const styles = ["island", "glassy", "opaque"];
        const idx = styles.indexOf(barStyle);
        barStyle = styles[(idx + 1) % styles.length];
        return barStyle;
    }

    function setStyle(styleName: string): bool {
        if (styleName === "island" || styleName === "glassy" || styleName === "opaque") {
            barStyle = styleName;
            return true;
        }
        return false;
    }

    FileView {
        id: baseView
        path: root.baseThemePath
        preload: true
        watchChanges: true
        printErrors: false

        onLoaded: {
            try {
                const raw = baseView.text();
                if (raw && raw.trim().length > 0) {
                    root._baseData = JSON.parse(raw);
                    root.applyMerged();
                }
            } catch (err) {
                console.warn("Theme: failed to parse base theme.json:", err);
            }
        }

        onFileChanged: baseView.reload()
    }

    FileView {
        id: overrideView
        path: root.overrideFile
        preload: true
        watchChanges: true
        printErrors: false

        onLoaded: {
            try {
                const raw = overrideView.text();
                if (raw && raw.trim().length > 0) {
                    root._overrideData = JSON.parse(raw);
                    root.applyMerged();
                }
            } catch (err) {
                console.warn("Theme: failed to parse override theme.json:", err);
            }
        }

        onLoadFailed: {
            root._overrideData = ({});
            root.applyMerged();
        }

        onFileChanged: overrideView.reload()
    }
}
