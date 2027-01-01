import QtQuick
import QtQuick.Layouts
import "../components"
import "../services"

IslandPill {
    id: root

    property var widgetConfig: ({})
    property string screenName: ""
    property var shellState: null

    readonly property string widgetId: (widgetConfig && widgetConfig.id) ? String(widgetConfig.id) : "media"
    readonly property var settings: (widgetConfig && widgetConfig.settings) ? widgetConfig.settings : ({})
    readonly property int maxLabelWidth: Number(settings.maxWidth || 220)
    readonly property bool popoverOpen: Boolean(
        shellState && shellState.activePopoverId === root.widgetId && shellState.activePopoverScreen === root.screenName
    )

    property bool scrubbing: false
    property bool scrubValid: false
    property real scrubPosition: 0
    property string scrubPlayerBus: ""
    property int scrubUniqueId: 0
    property int scrubTrackRevision: 0

    readonly property bool widgetVisible: MediaService.hasPlayer
    hovered: mediaMouse.containsMouse
    active: popoverOpen

    function cancelScrub(): void {
        scrubbing = false;
        scrubValid = false;
        scrubPlayerBus = "";
        scrubUniqueId = 0;
        scrubTrackRevision = 0;
    }

    onPopoverOpenChanged: {
        if (!popoverOpen) cancelScrub();
    }

    Connections {
        target: MediaService
        function onActiveDbusNameChanged(): void { root.cancelScrub(); }
        function onActiveUniqueIdChanged(): void { root.cancelScrub(); }
        function onTrackRevisionChanged(): void { root.cancelScrub(); }
        function onCanSeekChanged(): void {
            if (!MediaService.canSeek) root.cancelScrub();
        }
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
            text: MediaService.stateIcon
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
        parent: root
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
        cursorShape: Qt.PointingHandCursor
        onPressed: mouse => {
            if (mouse.button === Qt.LeftButton) {
                if (root.shellState) {
                    root.shellState.togglePopover(root.widgetId, root.screenName, "media");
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
            if (root.shellState) root.shellState.closePopover(root.widgetId, root.screenName);
        }

        ColumnLayout {
            width: 330
            spacing: 12

            RowLayout {
                Layout.fillWidth: true
                spacing: 12

                Rectangle {
                    Layout.preferredWidth: 68
                    Layout.preferredHeight: 68
                    radius: Theme.radius - 2
                    color: Theme.surfaceElevated
                    border.width: 1
                    border.color: Theme.border
                    clip: true

                    Image {
                        id: albumArt
                        anchors.fill: parent
                        source: mediaPopover.visible ? MediaService.trackArtUrl : ""
                        sourceSize: Qt.size(136, 136)
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        visible: status === Image.Ready
                    }

                    Text {
                        anchors.centerIn: parent
                        visible: albumArt.status !== Image.Ready
                        text: MediaService.playerIcon
                        color: Theme.warning
                        font.family: Theme.fontFamily
                        font.pixelSize: 28
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 3

                    Text {
                        Layout.fillWidth: true
                        text: MediaService.trackTitle || MediaService.identity
                        textFormat: Text.PlainText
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
                        textFormat: Text.PlainText
                        color: Theme.accentSecondary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                        elide: Text.ElideRight
                    }

                    Text {
                        Layout.fillWidth: true
                        visible: MediaService.trackAlbum.length > 0
                        text: MediaService.trackAlbum
                        textFormat: Text.PlainText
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

                Slider {
                    Layout.fillWidth: true
                    from: 0
                    to: Math.max(1, MediaService.length)
                    stepSize: Math.max(1, MediaService.length / 20)
                    interactive: MediaService.canSeek
                    value: root.scrubbing ? root.scrubPosition : MediaService.position
                    fillColor: Theme.accent
                    onDragStarted: startValue => {
                        if (!MediaService.canSeek || !MediaService.activeDbusName) {
                            root.cancelScrub();
                            return;
                        }
                        root.scrubPlayerBus = MediaService.activeDbusName;
                        root.scrubUniqueId = MediaService.activeUniqueId;
                        root.scrubTrackRevision = MediaService.trackRevision;
                        root.scrubPosition = startValue;
                        root.scrubValid = true;
                        root.scrubbing = true;
                    }
                    onMoved: newValue => {
                        if (!root.scrubValid) return;
                        root.scrubPosition = newValue;
                    }
                    onDragFinished: finalValue => {
                        if (!root.scrubValid) {
                            root.cancelScrub();
                            return;
                        }
                        const bus = root.scrubPlayerBus;
                        const uid = root.scrubUniqueId;
                        const rev = root.scrubTrackRevision;
                        root.cancelScrub();
                        MediaService.seekTo(finalValue, bus, uid, rev);
                    }
                    onDragCanceled: root.cancelScrub()
                }

                RowLayout {
                    Layout.fillWidth: true

                    Text {
                        text: MediaService.formatTime(root.scrubbing ? root.scrubPosition : MediaService.position)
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
                    implicitWidth: 36
                    implicitHeight: 36
                    radius: Theme.radius
                    opacity: MediaService.canGoPrevious ? 1.0 : 0.4
                    color: (MediaService.canGoPrevious && prevMouse.containsMouse) ? Theme.surfaceHover : Theme.surfaceElevated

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
                        enabled: MediaService.canGoPrevious
                        hoverEnabled: true
                        cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: MediaService.previous()
                    }
                }

                Rectangle {
                    implicitWidth: 44
                    implicitHeight: 44
                    radius: Theme.radius + 2
                    opacity: MediaService.canTogglePlaying ? 1.0 : 0.4
                    color: (MediaService.canTogglePlaying && playMouse.containsMouse) ? Theme.accentSecondary : Theme.accent

                    Text {
                        anchors.centerIn: parent
                        text: MediaService.actionIcon
                        color: Theme.accentForeground
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.iconSize + 2
                    }

                    MouseArea {
                        id: playMouse
                        anchors.fill: parent
                        enabled: MediaService.canTogglePlaying
                        hoverEnabled: true
                        cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: MediaService.togglePlaying()
                    }
                }

                Rectangle {
                    implicitWidth: 36
                    implicitHeight: 36
                    radius: Theme.radius
                    opacity: MediaService.canGoNext ? 1.0 : 0.4
                    color: (MediaService.canGoNext && nextMouse.containsMouse) ? Theme.surfaceHover : Theme.surfaceElevated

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
                        enabled: MediaService.canGoNext
                        hoverEnabled: true
                        cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: MediaService.next()
                    }
                }
            }

            Flow {
                Layout.fillWidth: true
                visible: MediaService.players.length > 1 || !MediaService.isAutoSelected
                spacing: 6

                Rectangle {
                    visible: !MediaService.isAutoSelected
                    implicitWidth: autoLabel.implicitWidth + 14
                    implicitHeight: 26
                    radius: Theme.radius - 2
                    color: autoMouse.containsMouse ? Theme.surfaceHover : Theme.surfaceElevated

                    Text {
                        id: autoLabel
                        anchors.centerIn: parent
                        text: "Auto"
                        textFormat: Text.PlainText
                        color: Theme.accentSecondary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 2
                    }

                    MouseArea {
                        id: autoMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: MediaService.autoSelect()
                    }
                }

                Repeater {
                    model: MediaService.players

                    delegate: Rectangle {
                        id: playerChip
                        required property var modelData
                        readonly property bool selected: MediaService.activePlayer && modelData.dbusName === MediaService.activePlayer.dbusName

                        implicitWidth: chipLabel.implicitWidth + 14
                        implicitHeight: 26
                        radius: Theme.radius - 2
                        color: selected ? Theme.accent : (chipMouse.containsMouse ? Theme.surfaceHover : Theme.surfaceElevated)

                        Text {
                            id: chipLabel
                            anchors.centerIn: parent
                            text: MediaService.playerIconFor(playerChip.modelData)
                                + " "
                                + (playerChip.modelData.identity || "Player")
                                + (playerChip.modelData.isPlaying ? " •" : "")
                            textFormat: Text.PlainText
                            color: playerChip.selected ? Theme.accentForeground : Theme.text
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
