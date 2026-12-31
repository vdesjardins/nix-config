import QtQuick

Loader {
    id: root

    property var widgetConfig: ({})
    property string screenName: ""
    property var shellState: null

    readonly property var builtinMap: ({
        "workspaces": Qt.resolvedUrl("WorkspacesWidget.qml"),
        "active-window": Qt.resolvedUrl("ActiveWindowWidget.qml"),
        "system-monitors": Qt.resolvedUrl("SystemMonitorsWidget.qml"),
        "desktop-toggles": Qt.resolvedUrl("DesktopTogglesWidget.qml"),
        "recording": Qt.resolvedUrl("RecordingWidget.qml"),
        "tray": Qt.resolvedUrl("TrayWidget.qml"),
        "gamemode": Qt.resolvedUrl("GameModeWidget.qml"),
        "media": Qt.resolvedUrl("MediaWidget.qml"),
        "audio": Qt.resolvedUrl("AudioWidget.qml"),
        "backlight": Qt.resolvedUrl("BacklightWidget.qml"),
        "ai-usage": Qt.resolvedUrl("AiUsageWidget.qml"),
        "network": Qt.resolvedUrl("NetworkWidget.qml"),
        "printer": Qt.resolvedUrl("PrinterWidget.qml"),
        "battery": Qt.resolvedUrl("BatteryWidget.qml"),
        "clock": Qt.resolvedUrl("ClockWidget.qml"),
        "notifications": Qt.resolvedUrl("NotificationsWidget.qml")
    })

    readonly property url resolvedSource: {
        const comp = (widgetConfig && widgetConfig.component) ? String(widgetConfig.component) : "";
        if (comp.length === 0) return "";
        if (builtinMap[comp]) return builtinMap[comp];
        if (comp.startsWith("/") || comp.startsWith("file://")) {
            return comp.startsWith("file://") ? comp : ("file://" + comp);
        }
        return Qt.resolvedUrl(comp);
    }

    source: resolvedSource
    active: resolvedSource.toString().length > 0
    // Bind host visibility to an explicit non-visual widgetVisible property to avoid
    // a Qt Quick parent->child effective-visibility deadlock where item.visible stays false.
    // qmllint disable missing-property
    visible: active && item !== null && (!("widgetVisible" in item) || Boolean(item.widgetVisible))
    // qmllint enable missing-property

    function reportVisibility(): void {
        if (shellState && widgetConfig && widgetConfig.id) {
            shellState.setWidgetVisible(screenName, String(widgetConfig.id), visible);
        }
    }

    onVisibleChanged: reportVisibility()
    Component.onDestruction: {
        if (shellState && widgetConfig && widgetConfig.id) {
            shellState.setWidgetVisible(screenName, String(widgetConfig.id), false);
        }
    }

    onLoaded: {
        if (!item) return;
        // qmllint disable missing-property
        if ("widgetConfig" in item) item.widgetConfig = Qt.binding(() => root.widgetConfig);
        if ("screenName" in item) item.screenName = Qt.binding(() => root.screenName);
        if ("shellState" in item) item.shellState = Qt.binding(() => root.shellState);
        // qmllint enable missing-property
        reportVisibility();
    }
}
