import QtQuick
import Quickshell.Io
import Quickshell
import "../services"

// Turns PipeWire and backlight changes into OSD requests, whatever caused them.
Item {
    id: root

    required property var shellState

    // Hardware reports its initial state shortly after startup; do not announce it.
    property bool armed: false
    property var _sink: null
    property var _source: null
    property int _brightness: -1

    readonly property string sinkState: AudioService.hasSink
        ? AudioService.sink.id + ":" + Math.round(AudioService.sinkVolume * 100) + ":" + AudioService.sinkMuted
        : ""
    readonly property string sourceState: AudioService.hasSource
        ? AudioService.source.id + ":" + AudioService.sourceMuted
        : ""
    readonly property int brightnessState: BacklightService.available ? BacklightService.percent : -1

    // A different node id means the default device changed, not its level.
    function sameNode(previous: var, next: string): bool {
        return Boolean(previous) && next.length > 0 && previous.split(":")[0] === next.split(":")[0];
    }

    function popoverOpen(component: string): bool {
        return root.shellState.activePopoverComponent === component;
    }

    onSinkStateChanged: {
        if (root.armed && root.sameNode(root._sink, root.sinkState) && !root.popoverOpen("audio")) {
            root.shellState.showOsd(
                AudioService.sinkIcon,
                AudioService.sinkMuted ? "Muted" : Math.round(AudioService.sinkVolume * 100) + "%",
                AudioService.sinkMuted ? 0 : AudioService.sinkVolume);
        }
        root._sink = root.sinkState;
    }

    // Only mute changes: applications adjust microphone gain on their own.
    onSourceStateChanged: {
        if (root.armed && root.sameNode(root._source, root.sourceState) && !root.popoverOpen("audio")) {
            root.shellState.showOsd(
                AudioService.sourceIcon,
                AudioService.sourceMuted ? "Microphone Muted" : "Microphone On",
                -1);
        }
        root._source = root.sourceState;
    }

    onBrightnessStateChanged: {
        if (root.armed && root._brightness >= 0 && root.brightnessState >= 0 && !root.popoverOpen("backlight")) {
            root.shellState.showOsd(BacklightService.icon, root.brightnessState + "%", root.brightnessState / 100);
        }
        root._brightness = root.brightnessState;
    }

    Timer {
        interval: 1000
        running: true
        onTriggered: root.armed = true
    }

    Process {
        running: true
        command: [Quickshell.env("QUICKSHELL_UDEVADM_BIN") || "udevadm", "monitor", "--udev", "--subsystem-match=backlight"]
        stdout: SplitParser {
            onRead: line => {
                if (line.indexOf(" change ") !== -1) BacklightService.refresh();
            }
        }
    }

    Component.onCompleted: {
        root._sink = root.sinkState;
        root._source = root.sourceState;
        root._brightness = root.brightnessState;
        BacklightService.refresh();
    }
}
