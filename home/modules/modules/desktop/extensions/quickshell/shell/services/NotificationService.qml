pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Notifications

Singleton {
    id: root

    readonly property bool enabled: Manifest.notificationsEnabled
    // Another daemon can hold the bus name; the server then receives nothing.
    readonly property bool available: enabled && _ownsName
    readonly property int historyLimit: 50
    readonly property int toastLimit: 5
    readonly property int defaultTimeoutMs: 10000

    property alias dnd: persisted.dnd
    property bool centerOpen: false
    property var centerScreen: null

    // Newest first.
    property var entries: []
    property var popups: []
    property var _hidden: []
    property bool _ownsName: false
    property bool _ownerKnown: false
    property int _retryMs: 500

    // Transient notifications never enter the history.
    readonly property var history: entries.filter(e => !e.isTransient)

    PersistentProperties {
        id: persisted
        reloadableId: "notifications"
        property bool dnd: false
    }

    Component {
        id: entryComponent
        NotificationEntry {}
    }

    // Only claim org.freedesktop.Notifications when the shell owns notifications.
    LazyLoader {
        active: root.enabled

        NotificationServer {
            actionsSupported: true
            bodySupported: true
            bodyMarkupSupported: false
            // Raw image data is not validated by Quickshell; never request it.
            imageSupported: false
            persistenceSupported: true
            keepOnReload: true
            onNotification: notification => root._receive(notification)
        }
    }

    Process {
        id: ownerMonitor
        command: [
            Quickshell.env("QUICKSHELL_GDBUS_BIN") || "gdbus", "monitor", "--session",
            "--dest", "org.freedesktop.Notifications"
        ]
        stdout: SplitParser {
            // Printed at startup and on every change of owner.
            onRead: line => {
                if (line.startsWith("The name ")) root._queryOwner();
            }
        }
        onExited: (_code, _status) => {
            root._ownsName = false;
            root._ownerKnown = false;
        }
    }

    // Start the monitor, and start it again if it stops.
    Timer {
        interval: 2000
        repeat: true
        triggeredOnStart: true
        running: root.enabled && !ownerMonitor.running
        onTriggered: ownerMonitor.running = true
    }

    Process {
        id: ownerQuery
        command: [
            Quickshell.env("QUICKSHELL_BUSCTL_BIN") || "busctl", "--user", "--auto-start=no", "call",
            "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
            "GetConnectionUnixProcessID", "s", "org.freedesktop.Notifications"
        ]
        stdout: StdioCollector {
            onStreamFinished: {
                const match = /^u (\d+)$/.exec(text.trim());
                if (!match) return;
                root._ownsName = Number(match[1]) === Quickshell.processId;
                root._ownerKnown = true;
                root._retryMs = 500;
            }
        }
    }

    // A failed query has no other trigger to run it again.
    Timer {
        interval: root._retryMs
        repeat: true
        running: root.enabled && !root._ownerKnown
        onTriggered: {
            root._retryMs = Math.min(30000, root._retryMs * 2);
            root._queryOwner();
        }
    }

    function _queryOwner(): void {
        root._ownerKnown = false;
        ownerQuery.running = false;
        ownerQuery.running = true;
    }

    Connections {
        target: Quickshell

        function onScreensChanged(): void {
            if (root.centerOpen && Quickshell.screens.indexOf(root.centerScreen) === -1) {
                root.centerOpen = false;
            }
        }
    }

    function _without(list: var, entry: var): var {
        return list.filter(e => e !== entry);
    }

    function _receive(notification: var): void {
        // Leaving it untracked closes it: a reload must not strand transients.
        if (notification.lastGeneration && notification.transient) return;
        notification.tracked = true;

        const entry = entryComponent.createObject(root, { source: notification });
        if (notification.lastGeneration) {
            root.entries = [entry].concat(root.entries);
            root._remember(entry);
        } else {
            root._present(entry);
        }
    }

    // Arrivals and replacements share one path, so that Do Not Disturb, ordering
    // and the history limit apply to both.
    function _present(entry: var): void {
        root.entries = [entry].concat(root._without(root.entries, entry));
        root._hidden = root._without(root._hidden, entry);
        entry.recalled = false;
        if (root.dnd) {
            root._conceal(entry);
        } else {
            root.popups = [entry].concat(root._without(root.popups, entry));
            entry.restart();
        }
        Qt.callLater(root._trim);
    }

    function _trim(): void {
        root.history.slice(root.historyLimit).forEach(e => root.dismiss(e));
        root.entries.filter(e => e.isTransient).slice(root.historyLimit).forEach(e => root.dismiss(e));
    }

    function _remember(entry: var): void {
        root._hidden = root._without(root._hidden, entry).concat([entry]);
    }

    // Keep a toast off screen without telling the sender.
    function _conceal(entry: var): void {
        root.popups = root._without(root.popups, entry);
        if (entry.isTransient) {
            root.expire(entry);
        } else {
            root._remember(entry);
        }
    }

    function remove(entry: var): void {
        if (root.entries.indexOf(entry) === -1) return;
        entry.source = null;
        root.entries = root._without(root.entries, entry);
        root.popups = root._without(root.popups, entry);
        root._hidden = root._without(root._hidden, entry);
        entry.destroy();
    }

    function dismiss(entry: var): void {
        const notification = entry.source;
        root.remove(entry);
        if (notification) notification.dismiss();
    }

    function expire(entry: var): void {
        const notification = entry.source;
        root.remove(entry);
        if (notification) notification.expire();
    }

    // The user closed the toast: tell the sender, keep a copy to recall.
    function hideToast(entry: var): void {
        if (!entry || root.entries.indexOf(entry) === -1) return;
        if (entry.isTransient) {
            root.dismiss(entry);
            return;
        }
        root.popups = root._without(root.popups, entry);
        root._remember(entry);
        const notification = entry.source;
        if (notification) {
            entry.source = null;
            entry.actions = [];
            notification.dismiss();
        }
    }

    // A toast that times out stays actionable in the Notification Center.
    function expireToast(entry: var): void {
        root._conceal(entry);
    }

    function replaced(entry: var): void {
        if (root.entries.indexOf(entry) !== -1) root._present(entry);
    }

    function dismissToasts(): void {
        // Oldest first, so that recall returns the newest.
        root.popups.slice().reverse().forEach(e => root.hideToast(e));
    }

    function recallLast(): void {
        if (root._hidden.length === 0) return;
        const entry = root._hidden[root._hidden.length - 1];
        root._hidden = root._hidden.slice(0, -1);
        // Recalled toasts stay until dismissed.
        entry.recalled = true;
        root.popups = [entry].concat(root.popups);
    }

    function clearAll(): void {
        root.history.slice().forEach(e => root.dismiss(e));
    }

    function setDnd(value: bool): void {
        root.dnd = value;
        if (value) root.popups.slice().reverse().forEach(e => root._conceal(e));
        DesktopTogglesService.refresh();
    }

    function focusedScreen(): var {
        const output = NiriService.focusedWorkspace ? NiriService.focusedWorkspace.output : "";
        return Quickshell.screens.find(s => s.name === output) || Quickshell.screens[0] || null;
    }

    function toggleCenter(screen: var): bool {
        if (!root.available) return false;
        root.centerScreen = screen || root.focusedScreen();
        root.centerOpen = !root.centerOpen;
        root.popups.forEach(e => e.hovered = false);
        return root.centerOpen;
    }
}
