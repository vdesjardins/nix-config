pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Networking

Singleton {
    id: root

    readonly property bool nmAvailable: Networking.backend !== NetworkBackendType.None
    readonly property var devices: {
        // qmllint disable missing-property
        return (nmAvailable && Networking.devices && Networking.devices.values) ? Networking.devices.values : [];
        // qmllint enable missing-property
    }

    readonly property var activeWiredDevice: {
        for (let i = 0; i < devices.length; i++) {
            const dev = devices[i];
            if (dev && dev.type === DeviceType.Wired && dev.connected) {
                return dev;
            }
        }
        return null;
    }

    readonly property var activeWifiDevice: {
        let fallback = null;
        for (let i = 0; i < devices.length; i++) {
            const dev = devices[i];
            if (dev && dev.type === DeviceType.Wifi) {
                if (dev.connected) return dev;
                if (fallback === null) fallback = dev;
            }
        }
        return fallback;
    }

    readonly property var activeWifiNetwork: {
        if (!activeWifiDevice || !activeWifiDevice.networks) return null;
        const nets = activeWifiDevice.networks.values || [];
        for (let i = 0; i < nets.length; i++) {
            if (nets[i] && nets[i].connected) return nets[i];
        }
        return null;
    }

    readonly property var wifiNetworks: {
        if (!activeWifiDevice || !activeWifiDevice.networks) return [];
        const nets = (activeWifiDevice.networks.values || []).filter(n => n && n.name && n.name.length > 0);
        const sorted = nets.slice();
        sorted.sort((a, b) => {
            if (a.connected !== b.connected) return a.connected ? -1 : 1;
            return (b.signalStrength || 0) - (a.signalStrength || 0);
        });
        return sorted.slice(0, 8);
    }

    readonly property bool nmConnected: Boolean(activeWiredDevice || (activeWifiDevice && activeWifiDevice.connected))

    readonly property bool connected: nmAvailable ? (nmConnected || SystemService.netConnected) : SystemService.netConnected

    readonly property string type: {
        if (activeWiredDevice) return "ethernet";
        if (activeWifiDevice && activeWifiDevice.connected) return "wifi";
        return SystemService.netType;
    }

    readonly property string iface: {
        if (activeWiredDevice && activeWiredDevice.name) return activeWiredDevice.name;
        if (activeWifiDevice && activeWifiDevice.connected && activeWifiDevice.name) return activeWifiDevice.name;
        return SystemService.netIface;
    }

    readonly property var _ifaceStats: {
        const map = SystemService.netInterfaces || ({});
        return (iface.length > 0 && map[iface]) ? map[iface] : null;
    }

    readonly property string essid: {
        if (activeWifiNetwork && activeWifiNetwork.name) return activeWifiNetwork.name;
        if (_ifaceStats && _ifaceStats.essid) return String(_ifaceStats.essid);
        return SystemService.netEssid;
    }

    readonly property int signalStrength: {
        if (activeWifiNetwork && activeWifiNetwork.signalStrength !== undefined) {
            const raw = Number(activeWifiNetwork.signalStrength);
            return raw <= 1.0 ? Math.round(raw * 100) : Math.round(raw);
        }
        if (_ifaceStats && _ifaceStats.signal !== undefined) return Number(_ifaceStats.signal);
        return SystemService.netSignal;
    }

    readonly property string ipAddress: {
        if (_ifaceStats && _ifaceStats.ip && String(_ifaceStats.ip).length > 0) {
            const cidr = Number(_ifaceStats.cidr || 0);
            return cidr > 0 ? (_ifaceStats.ip + "/" + cidr) : String(_ifaceStats.ip);
        }
        if (!nmAvailable && SystemService.netIp.length > 0) {
            return SystemService.netCidr > 0
                ? (SystemService.netIp + "/" + SystemService.netCidr)
                : SystemService.netIp;
        }
        return "";
    }

    readonly property bool wifiEnabled: nmAvailable ? Boolean(Networking.wifiEnabled) : (type === "wifi")
    readonly property bool canToggleWifi: nmAvailable && Boolean(Networking.wifiHardwareEnabled) && activeWifiDevice !== null

    readonly property string icon: {
        if (!connected) return "⚠";
        if (type === "ethernet") return "";
        return "";
    }

    property bool scanningRequested: false

    function toggleWifi(): void {
        if (!canToggleWifi) return;
        Networking.wifiEnabled = !Networking.wifiEnabled;
    }

    function _applyScanning(): void {
        for (let i = 0; i < devices.length; i++) {
            const dev = devices[i];
            if (dev && dev.type === DeviceType.Wifi && ("scannerEnabled" in dev)) {
                dev.scannerEnabled = root.scanningRequested && (dev === root.activeWifiDevice);
            }
        }
    }

    function setScanning(enabled: bool): void {
        root.scanningRequested = enabled;
        _applyScanning();
    }

    onActiveWifiDeviceChanged: _applyScanning()
    onDevicesChanged: _applyScanning()
}
