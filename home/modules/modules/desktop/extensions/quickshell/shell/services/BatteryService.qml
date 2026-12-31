pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower

Singleton {
    id: root

    readonly property var device: UPower.displayDevice
    readonly property bool hasBattery: Boolean(
        device && device.ready && device.isPresent && device.isLaptopBattery
    )

    readonly property int percentage: {
        if (!hasBattery) return 0;
        const raw = Number(device.percentage || 0);
        const scaled = raw <= 1.0 ? Math.round(raw * 100) : Math.round(raw);
        return Math.max(0, Math.min(100, scaled));
    }

    readonly property bool charging: hasBattery && (
        device.state === UPowerDeviceState.Charging
        || device.state === UPowerDeviceState.PendingCharge
    )
    readonly property bool fullyCharged: hasBattery && device.state === UPowerDeviceState.FullyCharged
    readonly property bool onBattery: Boolean(UPower.onBattery)
    readonly property real timeToEmpty: hasBattery ? Number(device.timeToEmpty || 0) : 0
    readonly property real timeToFull: hasBattery ? Number(device.timeToFull || 0) : 0
    readonly property real changeRate: hasBattery ? Number(device.changeRate || 0) : 0
    readonly property bool healthSupported: hasBattery && Boolean(device.healthSupported)
    readonly property int healthPercentage: {
        if (!healthSupported) return 0;
        const raw = Number(device.healthPercentage || 0);
        return raw <= 1.0 ? Math.round(raw * 100) : Math.round(raw);
    }

    readonly property string stateLabel: {
        if (!hasBattery) return "No Battery";
        return UPowerDeviceState.toString(device.state);
    }

    readonly property string icon: {
        if (charging) return "󰂄";
        if (percentage >= 90) return "";
        if (percentage >= 65) return "";
        if (percentage >= 40) return "";
        if (percentage >= 15) return "";
        return "";
    }

    property bool powerProfilesAvailable: false
    readonly property int powerProfile: PowerProfiles.profile
    readonly property bool hasPerformanceProfile: Boolean(PowerProfiles.hasPerformanceProfile)

    readonly property string busctlBin: {
        const envBin = Quickshell.env("QUICKSHELL_BUSCTL_BIN");
        return (envBin && envBin.length > 0) ? envBin : "busctl";
    }

    function setPowerProfile(profile: int): void {
        if (!powerProfilesAvailable) return;
        PowerProfiles.profile = profile;
    }

    function powerProfileLabel(profile: int): string {
        if (profile === PowerProfile.PowerSaver) return "Power Saver";
        if (profile === PowerProfile.Performance) return "Performance";
        return "Balanced";
    }

    function formatDuration(seconds: real): string {
        if (!seconds || seconds <= 0 || isNaN(seconds)) return "";
        const totalMins = Math.round(seconds / 60);
        const hours = Math.floor(totalMins / 60);
        const mins = totalMins % 60;
        if (hours > 0) return hours + "h " + mins + "m";
        return mins + "m";
    }

    // Probe power-profiles-daemon without D-Bus-activating it so profile buttons stay hidden when absent.
    Process {
        id: profileProbe
        command: [
            root.busctlBin,
            "--system",
            "--auto-start=no",
            "get-property",
            "org.freedesktop.UPower.PowerProfiles",
            "/org/freedesktop/UPower/PowerProfiles",
            "org.freedesktop.UPower.PowerProfiles",
            "ActiveProfile"
        ]
        running: root.hasBattery
        onExited: (code, _status) => {
            root.powerProfilesAvailable = (code === 0);
        }
    }
}
