import QtQuick
import QtQuick.Layouts
import Quickshell
import "./services"
import "./widgets"

PanelWindow {
    id: root

    required property var modelData
    required property var shellState

    readonly property string screenName: modelData ? (modelData.name || "") : ""
    readonly property bool isTop: Manifest.barPosition === "top"

    screen: modelData
    visible: !(shellState && shellState.zenMode)
    color: "transparent"

    anchors {
        left: true
        right: true
        top: isTop
        bottom: !isTop
    }

    implicitHeight: Manifest.barHeight
    exclusionMode: Manifest.barExclusiveZone ? ExclusionMode.Auto : ExclusionMode.Ignore

    Rectangle {
        id: barSurface
        anchors.fill: parent
        color: Theme.barBackground

        Behavior on color {
            ColorAnimation { duration: 160; easing.type: Easing.OutCubic }
        }

        Item {
            anchors.fill: parent
            anchors.leftMargin: 12
            anchors.rightMargin: 12
            anchors.topMargin: 6
            anchors.bottomMargin: 6

            RowLayout {
                id: leftSection
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                spacing: Theme.spacing

                Repeater {
                    model: Manifest.leftWidgets

                    delegate: WidgetHost {
                        required property var modelData
                        widgetConfig: modelData
                        screenName: root.screenName
                        shellState: root.shellState
                    }
                }
            }

            // Keep center section fixed to the monitor center (matching Waybar's fixed-center).
            RowLayout {
                id: centerSection
                anchors.centerIn: parent
                spacing: Theme.spacing

                Repeater {
                    model: Manifest.centerWidgets

                    delegate: WidgetHost {
                        required property var modelData
                        widgetConfig: modelData
                        screenName: root.screenName
                        shellState: root.shellState
                    }
                }
            }

            RowLayout {
                id: rightSection
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: Theme.spacing

                Repeater {
                    model: Manifest.rightWidgets

                    delegate: WidgetHost {
                        required property var modelData
                        widgetConfig: modelData
                        screenName: root.screenName
                        shellState: root.shellState
                    }
                }
            }
        }
    }
}
