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
    readonly property int maxLabelWidth: Number(settings.maxWidth || 260)
    readonly property var activeWin: NiriService.activeWindowForOutput(root.screenName)
    readonly property string displayTitle: {
        if (!activeWin) return "";
        const title = activeWin.title || "";
        const appId = activeWin.app_id || "";
        return title.length > 0 ? title : appId;
    }

    readonly property bool widgetVisible: displayTitle.length > 0
    hovered: winMouse.containsMouse

    RowLayout {
        spacing: 6

        Text {
            text: ""
            color: Theme.accentSecondary
            font.family: Theme.fontFamily
            font.pixelSize: Theme.iconSize - 2
            renderType: Text.NativeRendering
        }

        MarqueeText {
            text: root.displayTitle
            color: Theme.text
            maxWidth: root.maxLabelWidth
            paused: winMouse.containsMouse
        }
    }

    MouseArea {
        id: winMouse
        anchors.fill: parent
        parent: root
        hoverEnabled: true
    }
}
