import QtQuick
import QtQuick.Layouts
import "../components"
import "../services"

IslandPill {
    id: root

    property var widgetConfig: ({})
    property string screenName: ""
    property var shellState: null

    readonly property string widgetId: (widgetConfig && widgetConfig.id) ? String(widgetConfig.id) : "gamemode"
    readonly property bool popoverOpen: Boolean(
        shellState && shellState.activePopoverId === root.widgetId && shellState.activePopoverScreen === root.screenName
    )

    readonly property bool widgetVisible: SystemService.gamemodeActive
    hovered: gmMouse.containsMouse
    active: popoverOpen

    RowLayout {
        spacing: 5

        Text {
            text: ""
            color: Theme.success
            font.family: Theme.fontFamily
            font.pixelSize: Theme.iconSize
            renderType: Text.NativeRendering
        }

        Text {
            visible: SystemService.gamemodeCount > 1
            text: String(SystemService.gamemodeCount)
            color: Theme.success
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontSize - 1
            font.weight: Font.DemiBold
            renderType: Text.NativeRendering
        }
    }

    MouseArea {
        id: gmMouse
        anchors.fill: parent
        parent: root
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onPressed: {
            if (root.shellState) {
                root.shellState.togglePopover(root.widgetId, root.screenName, "gamemode");
            }
        }
    }

    AnchoredPopover {
        id: gmPopover
        anchorItem: root
        visible: root.popoverOpen && SystemService.gamemodeActive
        onDismissed: {
            if (root.shellState) root.shellState.closePopover(root.widgetId, root.screenName);
        }

        ColumnLayout {
            width: 220
            spacing: 6

            Text {
                text: " GameMode Active"
                color: Theme.success
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSize + 1
                font.weight: Font.DemiBold
            }

            Text {
                text: "Games running: " + SystemService.gamemodeCount
                color: Theme.text
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSize - 1
            }
        }
    }
}
