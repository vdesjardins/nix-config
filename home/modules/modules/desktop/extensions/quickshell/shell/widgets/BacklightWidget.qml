import QtQuick
import QtQuick.Layouts
import "../components"
import "../services"

IslandPill {
    id: root

    property var widgetConfig: ({})
    property string screenName: ""
    property var shellState: null

    readonly property string widgetId: (widgetConfig && widgetConfig.id) ? String(widgetConfig.id) : "backlight"
    readonly property var settings: (widgetConfig && widgetConfig.settings) ? widgetConfig.settings : ({})
    readonly property int step: Number(settings.step || 5)
    readonly property bool popoverOpen: Boolean(
        shellState && shellState.activePopoverId === root.widgetId && shellState.activePopoverScreen === root.screenName
    )

    readonly property bool widgetVisible: BacklightService.available
    hovered: blMouse.containsMouse
    active: popoverOpen

    onPopoverOpenChanged: {
        if (popoverOpen) BacklightService.refresh();
    }

    RowLayout {
        spacing: 5

        Text {
            text: BacklightService.percent + "%"
            color: Theme.text
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontSize
            renderType: Text.NativeRendering
        }

        Text {
            text: ""
            color: Theme.warning
            font.family: Theme.fontFamily
            font.pixelSize: Theme.iconSize - 1
            renderType: Text.NativeRendering
        }
    }

    MouseArea {
        id: blMouse
        anchors.fill: parent
        parent: root
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor

        onPressed: {
            if (root.shellState) {
                root.shellState.togglePopover(root.widgetId, root.screenName, "backlight");
            }
        }

        onWheel: wheel => {
            const delta = wheel.angleDelta.y > 0 ? root.step : -root.step;
            BacklightService.stepBrightness(delta);
        }
    }

    AnchoredPopover {
        id: backlightPopover
        anchorItem: root
        visible: root.popoverOpen && BacklightService.available
        onDismissed: {
            if (root.shellState) root.shellState.closePopover(root.widgetId, root.screenName);
        }

        ColumnLayout {
            width: 260
            spacing: 10

            RowLayout {
                Layout.fillWidth: true

                Text {
                    text: BacklightService.icon + " Brightness"
                    color: Theme.text
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize + 1
                    font.weight: Font.DemiBold
                }

                Item { Layout.fillWidth: true }

                Text {
                    text: BacklightService.percent + "%"
                    color: Theme.warning
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize
                    font.weight: Font.DemiBold
                }
            }

            Slider {
                Layout.fillWidth: true
                from: 1
                to: 100
                stepSize: root.step
                value: BacklightService.percent
                fillColor: Theme.warning
                onMoved: newValue => BacklightService.setPercent(Math.round(newValue))
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 6

                Repeater {
                    model: [25, 50, 75, 100]

                    delegate: Rectangle {
                        id: presetChip
                        required property int modelData
                        readonly property bool activePreset: Math.abs(BacklightService.percent - modelData) <= 2

                        Layout.fillWidth: true
                        implicitHeight: 26
                        radius: Theme.radius - 2
                        color: activePreset ? Theme.warning : (presetMouse.containsMouse ? Theme.surfaceHover : Theme.surfaceElevated)

                        Text {
                            anchors.centerIn: parent
                            text: presetChip.modelData + "%"
                            color: presetChip.activePreset ? Theme.accentForeground : Theme.text
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSize - 2
                        }

                        MouseArea {
                            id: presetMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: BacklightService.setPercent(presetChip.modelData)
                        }
                    }
                }
            }

            Text {
                visible: BacklightService.device.length > 0
                text: "Device: " + BacklightService.device
                textFormat: Text.PlainText
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSize - 2
            }
        }
    }
}
