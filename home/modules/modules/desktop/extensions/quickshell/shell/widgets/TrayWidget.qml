import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Services.SystemTray
import Quickshell.Widgets
import "../components"
import "../services"

IslandPill {
    id: root

    property var widgetConfig: ({})
    property string screenName: ""
    property var shellState: null

    readonly property string widgetId: (widgetConfig && widgetConfig.id) ? String(widgetConfig.id) : "tray"
    readonly property var settings: (widgetConfig && widgetConfig.settings) ? widgetConfig.settings : ({})
    readonly property int iconSize: Number(settings.iconSize || 18)
    readonly property int itemSpacing: Number(settings.spacing || 8)
    readonly property bool showPassive: Boolean(settings.showPassive)
    readonly property int maxVisible: Math.max(1, Number(settings.maxVisible || 6))

    readonly property var filteredItems: {
        // qmllint disable missing-property
        const all = (SystemTray.items && SystemTray.items.values) ? SystemTray.items.values : [];
        // qmllint enable missing-property
        return all.filter(item => item && (root.showPassive || item.status !== Status.Passive));
    }

    readonly property var visibleItems: filteredItems.slice(0, maxVisible)
    readonly property var overflowItems: filteredItems.slice(maxVisible)
    readonly property int overflowCount: overflowItems.length
    readonly property bool popoverOpen: Boolean(
        shellState && shellState.activePopoverId === root.widgetId && shellState.activePopoverScreen === root.screenName
    )

    readonly property bool widgetVisible: filteredItems.length > 0
    horizontalPadding: 8

    RowLayout {
        spacing: root.itemSpacing

        Repeater {
            model: root.visibleItems

            delegate: Item {
                id: trayDelegate
                required property var modelData
                required property int index

                readonly property bool needsAttention: modelData && modelData.status === Status.NeedsAttention

                implicitWidth: root.iconSize + 6
                implicitHeight: root.iconSize + 6

                Rectangle {
                    anchors.fill: parent
                    radius: Math.max(4, Theme.radius - 4)
                    color: trayMouse.containsMouse ? Theme.surfaceHover : "transparent"
                    border.width: trayDelegate.needsAttention ? 1 : 0
                    border.color: Theme.warning
                }

                IconImage {
                    anchors.centerIn: parent
                    implicitSize: root.iconSize
                    source: trayDelegate.modelData ? trayDelegate.modelData.icon : ""
                }

                QsMenuAnchor {
                    id: itemMenu
                    menu: trayDelegate.modelData ? trayDelegate.modelData.menu : null
                    anchor.item: trayDelegate
                    anchor.edges: Manifest.barPosition === "top" ? Edges.Bottom : Edges.Top
                    anchor.gravity: Manifest.barPosition === "top" ? Edges.Bottom : Edges.Top
                }

                MouseArea {
                    id: trayMouse
                    anchors.fill: parent
                    anchors.topMargin: (parent.height - root.height) / 2
                    anchors.bottomMargin: (parent.height - root.height) / 2
                    anchors.leftMargin: trayDelegate.index === 0 ? -root.horizontalPadding : -root.itemSpacing / 2
                    anchors.rightMargin: trayDelegate.index === root.visibleItems.length - 1 && root.overflowCount === 0
                        ? -root.horizontalPadding : -root.itemSpacing / 2
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
                    cursorShape: Qt.PointingHandCursor

                    onPressed: mouse => {
                        const item = trayDelegate.modelData;
                        if (!item) return;
                        if (mouse.button === Qt.LeftButton) {
                            if (item.onlyMenu && item.hasMenu) {
                                itemMenu.open();
                            } else {
                                item.activate();
                            }
                        } else if (mouse.button === Qt.RightButton) {
                            if (item.hasMenu) {
                                itemMenu.open();
                            } else {
                                item.secondaryActivate();
                            }
                        } else if (mouse.button === Qt.MiddleButton) {
                            item.secondaryActivate();
                        }
                    }

                    onWheel: wheel => {
                        const item = trayDelegate.modelData;
                        if (!item) return;
                        const delta = wheel.angleDelta.y !== 0 ? wheel.angleDelta.y : wheel.angleDelta.x;
                        const horizontal = wheel.angleDelta.y === 0;
                        item.scroll(delta, horizontal);
                    }
                }
            }
        }

        Rectangle {
            id: overflowButton
            visible: root.overflowCount > 0
            implicitWidth: overflowLabel.implicitWidth + 10
            implicitHeight: root.iconSize + 4
            radius: Math.max(4, Theme.radius - 4)
            color: (root.popoverOpen || overflowMouse.containsMouse) ? Theme.surfaceHover : Theme.surfaceElevated

            Text {
                id: overflowLabel
                anchors.centerIn: parent
                text: "+" + root.overflowCount
                textFormat: Text.PlainText
                color: Theme.accentSecondary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSize - 2
                renderType: Text.NativeRendering
            }

            MouseArea {
                id: overflowMouse
                anchors.fill: parent
                anchors.topMargin: (parent.height - root.height) / 2
                anchors.bottomMargin: (parent.height - root.height) / 2
                anchors.leftMargin: -root.itemSpacing / 2
                anchors.rightMargin: -root.horizontalPadding
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onPressed: {
                    if (root.shellState) {
                        root.shellState.togglePopover(root.widgetId, root.screenName, "tray");
                    }
                }
            }
        }
    }

    AnchoredPopover {
        id: overflowPopover
        anchorItem: overflowButton
        visible: root.popoverOpen && root.overflowCount > 0
        onDismissed: {
            if (root.shellState) root.shellState.closePopover(root.widgetId, root.screenName);
        }

        ColumnLayout {
            width: 220
            spacing: 6

            Text {
                text: "More Tray Apps"
                color: Theme.text
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSize
                font.weight: Font.DemiBold
            }

            Repeater {
                model: root.overflowItems

                delegate: Rectangle {
                    id: overflowRow
                    required property var modelData

                    Layout.fillWidth: true
                    implicitHeight: 30
                    radius: Theme.radius - 3
                    color: overflowRowMouse.containsMouse ? Theme.surfaceHover : "transparent"

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 6
                        anchors.rightMargin: 6
                        spacing: 8

                        IconImage {
                            implicitSize: root.iconSize
                            source: overflowRow.modelData ? overflowRow.modelData.icon : ""
                        }

                        Text {
                            Layout.fillWidth: true
                            text: overflowRow.modelData ? (overflowRow.modelData.title || overflowRow.modelData.id || "App") : ""
                            textFormat: Text.PlainText
                            color: Theme.text
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSize - 1
                            elide: Text.ElideRight
                        }
                    }

                    QsMenuAnchor {
                        id: overflowItemMenu
                        menu: overflowRow.modelData ? overflowRow.modelData.menu : null
                        anchor.item: overflowRow
                        anchor.edges: Manifest.barPosition === "top" ? Edges.Bottom : Edges.Top
                        anchor.gravity: Manifest.barPosition === "top" ? Edges.Bottom : Edges.Top
                    }

                    MouseArea {
                        id: overflowRowMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
                        cursorShape: Qt.PointingHandCursor

                        onClicked: mouse => {
                            const item = overflowRow.modelData;
                            if (!item) return;
                            if (mouse.button === Qt.LeftButton) {
                                if (item.onlyMenu && item.hasMenu) {
                                    overflowItemMenu.open();
                                } else {
                                    item.activate();
                                }
                            } else if (mouse.button === Qt.RightButton) {
                                if (item.hasMenu) {
                                    overflowItemMenu.open();
                                } else {
                                    item.secondaryActivate();
                                }
                            } else if (mouse.button === Qt.MiddleButton) {
                                item.secondaryActivate();
                            }
                        }

                        onWheel: wheel => {
                            const item = overflowRow.modelData;
                            if (!item) return;
                            const delta = wheel.angleDelta.y !== 0 ? wheel.angleDelta.y : wheel.angleDelta.x;
                            const horizontal = wheel.angleDelta.y === 0;
                            item.scroll(delta, horizontal);
                        }
                    }
                }
            }
        }
    }
}
