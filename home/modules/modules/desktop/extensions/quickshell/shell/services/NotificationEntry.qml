import QtQml
import QtQuick
import Quickshell.Services.Notifications

// One notification as the shell shows it. It outlives the D-Bus object, so a
// dismissed notification can report closure to its sender and stay recallable.
QtObject {
    id: entry

    property var source: null

    property string appName: ""
    property string summary: ""
    property string body: ""
    property string appIcon: ""
    property bool critical: false
    property bool isTransient: false
    property real progress: -1
    property var actions: []
    property int timeout: 0

    property bool recalled: false
    property bool hovered: false

    // Set by the surfaces that draw this entry.
    property bool fits: false
    property real toastY: -1
    property bool inDrawer: false

    readonly property int position: NotificationService.popups.indexOf(entry)
    readonly property bool shown: position !== -1 && position < NotificationService.toastLimit && fits
    // Waiting toasts keep their full time; transient ones expire on schedule.
    readonly property bool counting: position !== -1 && (shown || isTransient)

    property Timer expiry: Timer {
        interval: Math.max(1, entry.timeout)
        running: entry.timeout > 0 && entry.counting && !entry.recalled && !entry.hovered
        onTriggered: NotificationService.expireToast(entry)
    }

    // qmllint disable missing-property
    property Connections updates: Connections {
        target: entry.source

        function onClosed(): void { NotificationService.remove(entry); }
        function onAppNameChanged(): void { entry.queueReplaced(); }
        function onAppIconChanged(): void { entry.queueReplaced(); }
        function onSummaryChanged(): void { entry.queueReplaced(); }
        function onBodyChanged(): void { entry.queueReplaced(); }
        function onUrgencyChanged(): void { entry.queueReplaced(); }
        function onActionsChanged(): void { entry.queueReplaced(); }
        function onHintsChanged(): void { entry.queueReplaced(); }
        function onExpireTimeoutChanged(): void { entry.queueReplaced(); }
    }
    // qmllint enable missing-property

    // A renamed action keeps its object, so the list itself does not change.
    property Instantiator labels: Instantiator {
        model: entry.source ? entry.actions : []

        delegate: Connections {
            required property var modelData
            target: modelData

            function onTextChanged(): void { entry.queueReplaced(); }
        }
    }

    // A replacement changes several properties at once; handle it one time.
    function queueReplaced(): void {
        Qt.callLater(entry.applyReplaced);
    }

    function applyReplaced(): void {
        if (!entry.source) return;
        entry.sync();
        NotificationService.replaced(entry);
    }

    // The D-Bus expire_timeout is passed through in milliseconds; 0 means never.
    function timeoutFor(notification: var): int {
        if (notification.expireTimeout > 0) return notification.expireTimeout;
        if (notification.expireTimeout === 0 || notification.urgency === NotificationUrgency.Critical) return 0;
        return NotificationService.defaultTimeoutMs;
    }

    function sync(): void {
        const n = entry.source;
        const value = n.hints ? Number(n.hints.value) : NaN;
        entry.appName = n.appName;
        entry.summary = n.summary;
        entry.body = n.body;
        entry.appIcon = n.appIcon;
        entry.critical = n.urgency === NotificationUrgency.Critical;
        entry.isTransient = n.transient;
        entry.progress = isNaN(value) ? -1 : Math.max(0, Math.min(1, value / 100));
        entry.actions = (n.actions || []).slice();
        entry.timeout = entry.timeoutFor(n);
    }

    function invokeDefault(): void {
        const action = entry.actions.find(a => a.identifier === "default");
        if (action) action.invoke();
    }

    function restart(): void {
        if (entry.expiry.running) entry.expiry.restart();
    }

    Component.onCompleted: entry.sync()
}
