pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Services.Mpris

Singleton {
    id: root

    property string selectedDbusName: ""
    property var ignoredPlayers: []
    property bool positionTrackingActive: false

    readonly property var players: {
        const list = Mpris.players.values || [];
        const ignored = Array.isArray(ignoredPlayers) ? ignoredPlayers : [];
        return list.filter(p => {
            if (!p) return false;
            const id = (p.identity || "").toLowerCase();
            const entry = (p.desktopEntry || "").toLowerCase();
            return !ignored.some(name => {
                const needle = String(name).toLowerCase();
                return id.indexOf(needle) !== -1 || entry.indexOf(needle) !== -1;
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
        const playing = list.find(p => p.isPlaying);
        return playing || list[0];
    }

    readonly property bool hasPlayer: activePlayer !== null
    readonly property bool isPlaying: activePlayer ? Boolean(activePlayer.isPlaying) : false
    readonly property string identity: activePlayer ? (activePlayer.identity || "Media") : ""
    readonly property string trackTitle: activePlayer ? (activePlayer.trackTitle || "") : ""
    readonly property string trackArtist: activePlayer ? (activePlayer.trackArtist || "") : ""
    readonly property string trackAlbum: activePlayer ? (activePlayer.trackAlbum || "") : ""
    readonly property string trackArtUrl: activePlayer ? (activePlayer.trackArtUrl || "") : ""
    readonly property real position: activePlayer && activePlayer.positionSupported ? activePlayer.position : 0
    readonly property real length: activePlayer && activePlayer.lengthSupported ? activePlayer.length : 0
    readonly property bool canSeek: activePlayer ? Boolean(activePlayer.canSeek && activePlayer.lengthSupported && activePlayer.length > 0) : false

    readonly property string displayText: {
        if (!hasPlayer) return "";
        if (trackArtist.length > 0 && trackTitle.length > 0) {
            return trackArtist + " - " + trackTitle;
        }
        return trackTitle.length > 0 ? trackTitle : identity;
    }

    readonly property string playerIcon: {
        if (!activePlayer) return "";
        const key = ((activePlayer.desktopEntry || activePlayer.identity || "")).toLowerCase();
        if (key.indexOf("spotify") !== -1) return "";
        if (key.indexOf("firefox") !== -1) return "";
        if (key.indexOf("vlc") !== -1) return "󰕼";
        if (key.indexOf("mpv") !== -1) return "";
        return "";
    }

    readonly property string statusIcon: isPlaying ? "" : ""

    function formatTime(seconds: real): string {
        if (!seconds || seconds < 0 || isNaN(seconds)) return "0:00";
        const total = Math.floor(seconds);
        const mins = Math.floor(total / 60);
        const secs = total % 60;
        return mins + ":" + (secs < 10 ? "0" + secs : String(secs));
    }

    function selectPlayer(player: var): void {
        selectedDbusName = player ? (player.dbusName || "") : "";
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

    function seekTo(seconds: real): void {
        if (!activePlayer || !canSeek) return;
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
