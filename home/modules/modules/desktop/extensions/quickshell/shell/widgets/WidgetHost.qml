import QtQuick

Loader {
    id: root

    property var widgetConfig: ({})
    property string screenName: ""
    property var shellState: null

    readonly property var builtinMap: ({
        "workspaces": Qt.resolvedUrl("WorkspacesWidget.qml"),
        "active-window": Qt.resolvedUrl("ActiveWindowWidget.qml"),
        "media": Qt.resolvedUrl("MediaWidget.qml"),
        "audio": Qt.resolvedUrl("AudioWidget.qml"),
        "clock": Qt.resolvedUrl("ClockWidget.qml")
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

    onLoaded: {
        if (!item) return;
        if ("widgetConfig" in item) item.widgetConfig = Qt.binding(() => root.widgetConfig);
        if ("screenName" in item) item.screenName = Qt.binding(() => root.screenName);
        if ("shellState" in item) item.shellState = Qt.binding(() => root.shellState);
    }
}
