pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Services.Pipewire

Singleton {
    id: root

    readonly property var sink: Pipewire.defaultAudioSink
    readonly property var source: Pipewire.defaultAudioSource

    readonly property bool ready: Boolean(Pipewire.ready)
    readonly property bool hasSink: Boolean(sink && sink.ready && sink.audio)
    readonly property bool hasSource: Boolean(source && source.ready && source.audio)

    readonly property real sinkVolume: hasSink ? sink.audio.volume : 0
    readonly property bool sinkMuted: hasSink ? Boolean(sink.audio.muted) : true
    readonly property string sinkName: hasSink ? (sink.nickname || sink.description || sink.name || "Output") : "No Output"

    readonly property real sourceVolume: hasSource ? source.audio.volume : 0
    readonly property bool sourceMuted: hasSource ? Boolean(source.audio.muted) : true
    readonly property string sourceName: hasSource ? (source.nickname || source.description || source.name || "Input") : "No Input"

    // Enumerate candidate sinks/sources using constant identity/type properties so
    // unbound non-default PipeWire nodes are still selectable in the device switcher.
    readonly property var sinks: {
        // qmllint disable missing-property
        const all = (Pipewire.nodes && Pipewire.nodes.values) ? Pipewire.nodes.values : [];
        // qmllint enable missing-property
        return all.filter(n => n && !n.isStream && n.isSink && ((n.type & PwNodeType.AudioSink) === PwNodeType.AudioSink));
    }

    readonly property var sources: {
        // qmllint disable missing-property
        const all = (Pipewire.nodes && Pipewire.nodes.values) ? Pipewire.nodes.values : [];
        // qmllint enable missing-property
        return all.filter(n => n && !n.isStream && !n.isSink && ((n.type & PwNodeType.AudioSource) === PwNodeType.AudioSource));
    }

    readonly property string sinkIcon: {
        if (!hasSink || sinkMuted) return "󰖁";
        if (sinkVolume < 0.34) return "󰕿";
        if (sinkVolume < 0.67) return "󰖀";
        return "󰕾";
    }

    readonly property string sourceIcon: (!hasSource || sourceMuted) ? "󰍭" : "󰍬"

    function nodeLabel(node: var): string {
        if (!node) return "Unknown";
        return node.nickname || node.description || node.name || "Audio Device";
    }

    function setSinkVolume(value: real, maxVolume: real): void {
        if (!hasSink) return;
        const cap = maxVolume > 0 ? maxVolume : 1.5;
        sink.audio.volume = Math.max(0, Math.min(cap, value));
    }

    function stepSinkVolume(delta: real, maxVolume: real): void {
        setSinkVolume(sinkVolume + delta, maxVolume);
    }

    function toggleSinkMute(): void {
        if (!hasSink) return;
        sink.audio.muted = !sink.audio.muted;
    }

    function setSourceVolume(value: real, maxVolume: real): void {
        if (!hasSource) return;
        const cap = maxVolume > 0 ? maxVolume : 1.5;
        source.audio.volume = Math.max(0, Math.min(cap, value));
    }

    function stepSourceVolume(delta: real, maxVolume: real): void {
        setSourceVolume(sourceVolume + delta, maxVolume);
    }

    function toggleSourceMute(): void {
        if (!hasSource) return;
        source.audio.muted = !source.audio.muted;
    }

    function setDefaultSink(node: var): void {
        if (!node) return;
        Pipewire.preferredDefaultAudioSink = node;
    }

    function setDefaultSource(node: var): void {
        if (!node) return;
        Pipewire.preferredDefaultAudioSource = node;
    }

    PwObjectTracker {
        objects: [Pipewire.defaultAudioSink, Pipewire.defaultAudioSource]
    }
}
