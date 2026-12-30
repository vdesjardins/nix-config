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
    readonly property int maxLabelWidth: Number(settings.maxWidth || 220)
    readonly property bool popoverOpen: Boolean(
        shellState && shellState.activePopoverId === "media" && shellState.activePopoverScreen === root.screenName
    )

    visible: MediaService.hasPlayer
    hovered: mediaMouse.containsMouse
    active: popoverOpen

    Component.onCompleted: {
        if (Array.isArray(settings.ignoredPlayers)) {
            MediaService.ignoredPlayers = settings.ignoredPlayers;
        }
    }

    onPopoverOpenChanged: {
        MediaService.positionTrackingActive = popoverOpen;
    }

    RowLayout {
        spacing: 6

        Text {
            text: MediaService.playerIcon
            color: Theme.warning
            font.family: Theme.fontFamily
            font.pixelSize: Theme.iconSize
            renderType: Text.NativeRendering
        }

        Text {
            text: MediaService.statusIcon
            color: MediaService.isPlaying ? Theme.success : Theme.textMuted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontSize - 1
            renderType: Text.NativeRendering
        }

        MarqueeText {
            text: MediaService.displayText
            color: Theme.warning
            maxWidth: root.maxLabelWidth
            paused: mediaMouse.containsMouse || root.popoverOpen
        }
    }

    MouseArea {
        id: mediaMouse
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
        cursorShape: Qt.PointingHandCursor
        onClicked: mouse => {
            if (mouse.button === Qt.LeftButton) {
                if (root.shellState) {
                    root.shellState.togglePopover("media", root.screenName);
                }
            } else if (mouse.button === Qt.MiddleButton) {
                MediaService.togglePlaying();
            } else if (mouse.button === Qt.RightButton) {
                MediaService.next();
            }
        }
    }

    AnchoredPopover {
        id: mediaPopover
        anchorItem: root
        visible: root.popoverOpen && MediaService.hasPlayer
        onDismissed: {
            if (root.shellState) root.shellState.closePopovers();
        }

        ColumnLayout {
            width: 320
            spacing: 12

            RowLayout {
                Layout.fillWidth: true
                spacing: 12

                Rectangle {
                    Layout.preferredWidth: 64
                    Layout.preferredHeight: 64
                    radius: Theme.radius - 2
                    color: Theme.surfaceElevated
                    border.width: 1
                    border.color: Theme.border
                    clip: true

                    Image {
                        anchors.fill: parent
                        source: MediaService.trackArtUrl
                        fillMode: Image.PreserveAspectCrop
                        visible: status === Image.Ready
                    }

                    Text {
                        anchors.centerIn: parent
                        visible: MediaService.trackArtUrl.length === 0
                        text: MediaService.playerIcon
                        color: Theme.warning
                        font.family: Theme.fontFamily
                        font.pixelSize: 26
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 3

                    Text {
                        Layout.fillWidth: true
                        text: MediaService.trackTitle || MediaService.identity
                        color: Theme.text
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize + 1
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                    }

                    Text {
                        Layout.fillWidth: true
                        visible: MediaService.trackArtist.length > 0
                        text: MediaService.trackArtist
                        color: Theme.accentSecondary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                        elide: Text.ElideRight
                    }

                    Text {
                        Layout.fillWidth: true
                        visible: MediaService.trackAlbum.length > 0
                        text: MediaService.trackAlbum
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 2
                        elide: Text.ElideRight
                    }
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                visible: MediaService.length > 0
                spacing: 4

                Rectangle {
                    id: seekBar
                    Layout.fillWidth: true
                    Layout.preferredHeight: 8
                    radius: 4
                    color: Theme.surfaceElevated

                    Rectangle {
                        height: parent.height
                        radius: parent.radius
                        color: Theme.accent
                        width: MediaService.length > 0
                            ? Math.max(0, Math.min(parent.width, parent.width * (MediaService.position / MediaService.length)))
                            : 0

                        Behavior on width {
                            NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        enabled: MediaService.canSeek
                        cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: mouse => {
                            if (seekBar.width > 0) {
                                const ratio = Math.max(0, Math.min(1, mouse.x / seekBar.width));
                                MediaService.seekTo(ratio * MediaService.length);
                            }
                        }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true

                    Text {
                        text: MediaService.formatTime(MediaService.position)
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 2
                    }

                    Item { Layout.fillWidth: true }

                    Text {
                        text: MediaService.formatTime(MediaService.length)
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 2
                    }
                }
            }

            RowLayout {
                Layout.alignment: Qt.AlignHCenter
                spacing: 16

                Rectangle {
                    implicitWidth: 34
                    implicitHeight: 34
                    radius: Theme.radius
                    color: prevMouse.containsMouse ? Theme.surfaceHover : Theme.surfaceElevated

                    Text {
                        anchors.centerIn: parent
                        text: "󰒮"
                        color: Theme.text
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.iconSize
                    }

                    MouseArea {
                        id: prevMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: MediaService.previous()
                    }
                }

                Rectangle {
                    implicitWidth: 42
                    implicitHeight: 42
                    radius: Theme.radius + 2
                    color: playMouse.containsMouse ? Theme.accentSecondary : Theme.accent

                    Text {
                        anchors.centerIn: parent
                        text: MediaService.statusIcon
                        color: Theme.onAccent
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.iconSize + 2
                    }

                    MouseArea {
                        id: playMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: MediaService.togglePlaying()
                    }
                }

                Rectangle {
                    implicitWidth: 34
                    implicitHeight: 34
                    radius: Theme.radius
                    color: nextMouse.containsMouse ? Theme.surfaceHover : Theme.surfaceElevated

                    Text {
                        anchors.centerIn: parent
                        text: "󰒭"
                        color: Theme.text
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.iconSize
                    }

                    MouseArea {
                        id: nextMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: MediaService.next()
                    }
                }
            }

            Flow {
                Layout.fillWidth: true
                visible: MediaService.players.length > 1
                spacing: 6

                Repeater {
                    model: MediaService.players

                    delegate: Rectangle {
                        id: playerChip
                        required property var modelData
                        readonly property bool selected: MediaService.activePlayer && modelData.dbusName === MediaService.activePlayer.dbusName

                        implicitWidth: chipLabel.implicitWidth + 14
                        implicitHeight: 24
                        radius: Theme.radius - 2
                        color: selected ? Theme.accent : (chipMouse.containsMouse ? Theme.surfaceHover : Theme.surfaceElevated)

                        Text {
                            id: chipLabel
                            anchors.centerIn: parent
                            text: playerChip.modelData.identity || "Player"
                            color: playerChip.selected ? Theme.onAccent : Theme.text
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSize - 2
                        }

                        MouseArea {
                            id: chipMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: MediaService.selectPlayer(playerChip.modelData)
                        }
                    }
                }
            }
        }
    }
}
