import QtQuick
import QtQuick.Layouts
import "../components"
import "../services"

IslandPill {
    id: root

    property var widgetConfig: ({})
    property string screenName: ""
    property var shellState: null

    readonly property var settings: (widgetConfig && widgetConfig.settings) ? widgetConfig.settings : ({})
    readonly property string displayCondition: settings.displayCondition || "keep-named"
    readonly property var ignoredWorkspaces: settings.ignoreWorkspaces || ["scratchpad"]
    readonly property var iconMap: settings.icons || ({})

    readonly property var monitorWorkspaces: NiriService.workspacesForOutput(
        root.screenName,
        root.displayCondition,
        root.ignoredWorkspaces
    )

    readonly property bool widgetVisible: monitorWorkspaces.length > 0 || !NiriService.connected
    horizontalPadding: 6
    verticalPadding: 4

    function labelForWorkspace(ws: var): string {
        if (!ws) return "";
        const key = (ws.name !== null && ws.name !== undefined && String(ws.name).length > 0)
            ? String(ws.name)
            : String(ws.idx || "");
        if (iconMap && iconMap[key]) return String(iconMap[key]);
        if (iconMap && iconMap["default"]) return String(iconMap["default"]);
        return key.length > 0 ? key : "";
    }

    RowLayout {
        spacing: 4

        Repeater {
            model: root.monitorWorkspaces

            delegate: Rectangle {
                id: wsButton
                required property var modelData
                required property int index

                readonly property bool isFocused: Boolean(modelData.is_focused)
                readonly property bool isActive: Boolean(modelData.is_active)
                readonly property bool isUrgent: Boolean(modelData.is_urgent)

                implicitWidth: Math.max(28, wsLabel.implicitWidth + 14)
                implicitHeight: Theme.iconSize + 10
                radius: Math.max(4, Theme.radius - 3)
                color: {
                    if (isUrgent) return Theme.urgent;
                    if (isFocused) return Theme.accent;
                    if (isActive) return Theme.surfaceHover;
                    if (wsMouse.containsMouse) return Theme.accentSecondary;
                    return "transparent";
                }

                Behavior on color {
                    ColorAnimation { duration: 140; easing.type: Easing.OutCubic }
                }

                Text {
                    id: wsLabel
                    anchors.centerIn: parent
                    text: root.labelForWorkspace(wsButton.modelData)
                    color: (wsButton.isFocused || wsButton.isUrgent || wsMouse.containsMouse)
                        ? Theme.accentForeground
                        : (wsButton.isActive ? Theme.text : Theme.textMuted)
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.iconSize
                    renderType: Text.NativeRendering
                }

                MouseArea {
                    id: wsMouse
                    anchors.fill: parent
                    anchors.topMargin: (parent.height - root.height) / 2
                    anchors.bottomMargin: (parent.height - root.height) / 2
                    anchors.leftMargin: wsButton.index === 0 ? -root.horizontalPadding : -2
                    anchors.rightMargin: wsButton.index === root.monitorWorkspaces.length - 1 ? -root.horizontalPadding : -2
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onPressed: NiriService.focusWorkspaceById(wsButton.modelData.id)
                }
            }
        }

        Text {
            visible: !NiriService.connected
            text: "󰍹 niri?"
            color: Theme.textMuted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontSize
            renderType: Text.NativeRendering
        }
    }
}
