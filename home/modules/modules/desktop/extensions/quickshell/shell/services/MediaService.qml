pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Services.Mpris

Singleton {
    id: root

    property string selectedDbusName: ""
    property string lastActiveDbusName: ""
    property bool positionTrackingActive: false
    property int trackRevision: 0

    readonly property var _mediaWidgetSettings: {
        const list = Manifest.widgetsByComponent("media");
        return (list.length > 0 && list[0].settings) ? list[0].settings : ({});
    }

    readonly property string playerFilter: String(_mediaWidgetSettings.player || "").trim()
    readonly property var ignoredPlayers: Array.isArray(_mediaWidgetSettings.ignoredPlayers)
        ? _mediaWidgetSettings.ignoredPlayers
        : []

    readonly property bool isAutoSelected: selectedDbusName.length === 0

    readonly property var players: {
        // qmllint disable missing-property
        const list = (Mpris.players && Mpris.players.values) ? Mpris.players.values : [];
        // qmllint enable missing-property
        const ignored = Array.isArray(ignoredPlayers) ? ignoredPlayers : [];
        const filterNeedle = playerFilter.toLowerCase();
        return list.filter(p => {
            if (!p) return false;
            if (p.playbackState === MprisPlaybackState.Stopped) return false;
            const id = (p.identity || "").toLowerCase();
            const entry = (p.desktopEntry || "").toLowerCase();
            const bus = (p.dbusName || "").toLowerCase();
            // Exclude playerctld's proxy bus name so real players are not duplicated during Waybar coexistence.
            if (bus.indexOf("playerctld") !== -1) return false;
            if (filterNeedle.length > 0 && filterNeedle !== "playerctld") {
                if (id.indexOf(filterNeedle) === -1 && entry.indexOf(filterNeedle) === -1 && bus.indexOf(filterNeedle) === -1) {
                    return false;
                }
            }
            return !ignored.some(name => {
                const needle = String(name).toLowerCase();
                return needle.length > 0 && (
                    id.indexOf(needle) !== -1
                    || entry.indexOf(needle) !== -1
                    || bus.indexOf(needle) !== -1
                );
            });
        });
    }

    readonly property var activePlayer: {
        const list = root.players;
        if (!list || list.length === 0) return null;
        if (root.selectedDbusName.length > 0) {
            const pinned = list.find(p => p.dbusName === root.selectedDbusName);
            if (pinned) return pinned;
        }
        const playingList = list.filter(p => p.isPlaying);
        if (playingList.length > 0) {
            const stillPlaying = playingList.find(p => p.dbusName === root.lastActiveDbusName);
            return stillPlaying || playingList[0];
        }
        if (root.lastActiveDbusName.length > 0) {
            const last = list.find(p => p.dbusName === root.lastActiveDbusName);
            if (last) return last;
        }
        return list[0];
    }

    readonly property bool hasPlayer: activePlayer !== null
    readonly property bool isPlaying: activePlayer ? Boolean(activePlayer.isPlaying) : false
    readonly property bool canTogglePlaying: activePlayer ? Boolean(activePlayer.canTogglePlaying) : false
    readonly property bool canGoNext: activePlayer ? Boolean(activePlayer.canGoNext) : false
    readonly property bool canGoPrevious: activePlayer ? Boolean(activePlayer.canGoPrevious) : false
    readonly property string activeDbusName: activePlayer ? (activePlayer.dbusName || "") : ""
    readonly property int activeUniqueId: activePlayer ? Number(activePlayer.uniqueId) : 0
    readonly property string identity: activePlayer ? (activePlayer.identity || "Media") : ""
    readonly property string trackTitle: activePlayer ? (activePlayer.trackTitle || "") : ""
    readonly property string trackArtist: activePlayer ? (activePlayer.trackArtist || "") : ""
    readonly property string trackAlbum: activePlayer ? (activePlayer.trackAlbum || "") : ""
    readonly property string trackArtUrl: activePlayer ? (activePlayer.trackArtUrl || "") : ""
    readonly property real position: activePlayer && activePlayer.positionSupported ? activePlayer.position : 0
    readonly property real length: activePlayer && activePlayer.lengthSupported ? activePlayer.length : 0
    readonly property bool canSeek: activePlayer
        ? Boolean(activePlayer.canSeek && activePlayer.positionSupported && activePlayer.lengthSupported && activePlayer.length > 0)
        : false

    readonly property string displayText: {
        if (!hasPlayer) return "";
        if (trackArtist.length > 0 && trackTitle.length > 0) {
            return trackArtist + " - " + trackTitle;
        }
        return trackTitle.length > 0 ? trackTitle : identity;
    }

    readonly property string playerIcon: playerIconFor(activePlayer)
    // State glyph for the bar (matches Waybar: playing=, paused=); action glyph for the play/pause button.
    readonly property string stateIcon: isPlaying ? "" : ""
    readonly property string actionIcon: isPlaying ? "" : ""

    function _rememberPlaying(): void {
        const list = root.players || [];
        const playing = list.find(p => p.isPlaying && p.dbusName !== root.lastActiveDbusName)
            || list.find(p => p.isPlaying);
        if (playing && playing.dbusName) {
            root.lastActiveDbusName = playing.dbusName;
        }
    }

    onPlayersChanged: _rememberPlaying()
    onActivePlayerChanged: {
        root.trackRevision += 1;
        if (activePlayer && activePlayer.isPlaying && activePlayer.dbusName) {
            root.lastActiveDbusName = activePlayer.dbusName;
        }
    }

    Connections {
        target: root.activePlayer
        ignoreUnknownSignals: true
        function onPostTrackChanged(): void {
            root.trackRevision += 1;
        }
        function onIsPlayingChanged(): void {
            root._rememberPlaying();
        }
    }

    function playerIconFor(player: var): string {
        if (!player) return "";
        const key = ((player.desktopEntry || player.identity || "")).toLowerCase();
        if (key.indexOf("spotify") !== -1) return "";
        if (key.indexOf("firefox") !== -1) return "";
        if (key.indexOf("vlc") !== -1) return "󰕼";
        if (key.indexOf("mpv") !== -1) return "";
        if (key.indexOf("chrom") !== -1) return "";
        return "";
    }

    function formatTime(seconds: real): string {
        if (!seconds || seconds < 0 || isNaN(seconds)) return "0:00";
        const total = Math.floor(seconds);
        const mins = Math.floor(total / 60);
        const secs = total % 60;
        return mins + ":" + (secs < 10 ? "0" + secs : String(secs));
    }

    function selectPlayer(player: var): void {
        selectedDbusName = player ? (player.dbusName || "") : "";
        if (selectedDbusName.length > 0) {
            lastActiveDbusName = selectedDbusName;
        }
    }

    function autoSelect(): void {
        selectedDbusName = "";
    }

    function togglePlaying(): void {
        if (activePlayer && activePlayer.canTogglePlaying) {
            activePlayer.togglePlaying();
        }
    }

    function next(): void {
        if (activePlayer && activePlayer.canGoNext) {
            activePlayer.next();
        }
    }

    function previous(): void {
        if (activePlayer && activePlayer.canGoPrevious) {
            activePlayer.previous();
        }
    }

    function seekTo(seconds: real, expectedDbusName: string, expectedUniqueId: int, expectedRevision: int): void {
        if (!activePlayer || !canSeek) return;
        if (!expectedDbusName || activePlayer.dbusName !== expectedDbusName) return;
        if (Number(activePlayer.uniqueId) !== expectedUniqueId) return;
        if (root.trackRevision !== expectedRevision) return;
        const clamped = Math.max(0, Math.min(length, seconds));
        activePlayer.position = clamped;
    }

    Timer {
        interval: 1000
        repeat: true
        running: root.positionTrackingActive && root.isPlaying && root.activePlayer !== null
        onTriggered: {
            if (root.activePlayer) {
                root.activePlayer.positionChanged();
            }
        }
    }
}
