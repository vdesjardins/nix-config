pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    readonly property string socketPath: Quickshell.env("NIRI_SOCKET") || ""
    property bool connected: false
    property var workspaces: []
    property var windows: []
    property var focusedWindow: null
    property var focusedWorkspace: null
    property int eventCount: 0

    property var _pendingActions: []

    function workspacesForOutput(outputName: string, displayCondition: string, ignoredNames: var): var {
        const ignored = Array.isArray(ignoredNames) ? ignoredNames : [];
        const keepNamed = displayCondition === "keep-named";
        const list = (workspaces || []).filter(ws => {
            if (outputName && ws.output && ws.output !== outputName) return false;
            const wsName = ws.name !== null && ws.name !== undefined ? String(ws.name) : "";
            if (wsName.length > 0 && ignored.indexOf(wsName) !== -1) return false;
            if (keepNamed) {
                const hasName = wsName.length > 0;
                const hasWindow = ws.active_window_id !== null && ws.active_window_id !== undefined;
                if (!hasName && !ws.is_active && !ws.is_focused && !hasWindow) {
                    return false;
                }
            }
            return true;
        });
        list.sort((a, b) => (a.idx || 0) - (b.idx || 0));
        return list;
    }

    function activeWindowForOutput(outputName: string): var {
        const activeWs = (workspaces || []).find(ws => ws.output === outputName && ws.is_active);
        if (!activeWs || activeWs.active_window_id === null || activeWs.active_window_id === undefined) {
            return null;
        }
        return (windows || []).find(w => w.id === activeWs.active_window_id) || null;
    }

    // Always address workspaces by ID over NIRI_SOCKET: `niri msg` treats numeric names as indices.
    function focusWorkspaceById(workspaceId: int): void {
        sendAction({
            FocusWorkspace: {
                reference: { Id: workspaceId }
            }
        });
    }

    function focusWindowById(windowId: int): void {
        sendAction({
            FocusWindow: { id: windowId }
        });
    }

    function sendAction(actionObj: var): void {
        if (root.socketPath.length === 0) return;
        _pendingActions.push(JSON.stringify({ Action: actionObj }) + "\n");
        _flushPendingActions();
    }

    function _flushPendingActions(): void {
        if (_pendingActions.length === 0 || root.socketPath.length === 0) return;
        if (actionSocket.connected) {
            while (_pendingActions.length > 0) {
                actionSocket.write(_pendingActions.shift());
            }
            actionSocket.flush();
        } else {
            actionSocket.connected = true;
        }
    }

    function _recomputeFocused(): void {
        root.focusedWorkspace = (root.workspaces || []).find(ws => ws.is_focused) || null;
        root.focusedWindow = (root.windows || []).find(w => w.is_focused) || null;
    }

    function _handleEvent(line: string): void {
        if (!line || line.trim().length === 0) return;
        let msg;
        try {
            msg = JSON.parse(line);
        } catch (err) {
            return;
        }

        if (msg.Ok !== undefined || msg.Err !== undefined) return;
        root.eventCount += 1;

        if (msg.WorkspacesChanged && Array.isArray(msg.WorkspacesChanged.workspaces)) {
            root.workspaces = msg.WorkspacesChanged.workspaces;
            _recomputeFocused();
        } else if (msg.WorkspaceActivated) {
            const targetId = msg.WorkspaceActivated.id;
            const isFocused = Boolean(msg.WorkspaceActivated.focused);
            const target = (root.workspaces || []).find(ws => ws.id === targetId);
            const targetOutput = target ? target.output : "";
            root.workspaces = (root.workspaces || []).map(ws => {
                const copy = Object.assign({}, ws);
                if (ws.output === targetOutput) {
                    copy.is_active = (ws.id === targetId);
                }
                if (isFocused) {
                    copy.is_focused = (ws.id === targetId);
                }
                return copy;
            });
            _recomputeFocused();
        } else if (msg.WorkspaceActiveWindowChanged) {
            const wsId = msg.WorkspaceActiveWindowChanged.workspace_id;
            const winId = msg.WorkspaceActiveWindowChanged.active_window_id;
            root.workspaces = (root.workspaces || []).map(ws => {
                if (ws.id !== wsId) return ws;
                const copy = Object.assign({}, ws);
                copy.active_window_id = winId;
                return copy;
            });
            _recomputeFocused();
        } else if (msg.WorkspaceUrgencyChanged) {
            const wsId = msg.WorkspaceUrgencyChanged.id;
            const urgent = Boolean(msg.WorkspaceUrgencyChanged.urgent);
            root.workspaces = (root.workspaces || []).map(ws => {
                if (ws.id !== wsId) return ws;
                const copy = Object.assign({}, ws);
                copy.is_urgent = urgent;
                return copy;
            });
            _recomputeFocused();
        } else if (msg.WindowsChanged && Array.isArray(msg.WindowsChanged.windows)) {
            root.windows = msg.WindowsChanged.windows;
            _recomputeFocused();
        } else if (msg.WindowOpenedOrChanged && msg.WindowOpenedOrChanged.window) {
            const win = msg.WindowOpenedOrChanged.window;
            let replaced = false;
            const updated = (root.windows || []).map(w => {
                if (w.id === win.id) {
                    replaced = true;
                    return win;
                }
                if (win.is_focused && w.is_focused) {
                    const copy = Object.assign({}, w);
                    copy.is_focused = false;
                    return copy;
                }
                return w;
            });
            if (!replaced) updated.push(win);
            root.windows = updated;
            _recomputeFocused();
        } else if (msg.WindowClosed) {
            const closedId = msg.WindowClosed.id;
            root.windows = (root.windows || []).filter(w => w.id !== closedId);
            _recomputeFocused();
        } else if (msg.WindowFocusChanged) {
            const focusedId = msg.WindowFocusChanged.id;
            root.windows = (root.windows || []).map(w => {
                const copy = Object.assign({}, w);
                copy.is_focused = (focusedId !== null && focusedId !== undefined && w.id === focusedId);
                return copy;
            });
            _recomputeFocused();
        }
    }

    Socket {
        id: eventSocket
        path: root.socketPath
        connected: root.socketPath.length > 0

        onConnectionStateChanged: {
            root.connected = eventSocket.connected;
            if (eventSocket.connected) {
                eventSocket.write("\"EventStream\"\n");
                eventSocket.flush();
            } else if (root.socketPath.length > 0) {
                reconnectTimer.restart();
            }
        }

        parser: SplitParser {
            splitMarker: "\n"
            onRead: data => root._handleEvent(data)
        }
    }

    Socket {
        id: actionSocket
        path: root.socketPath
        connected: false

        onConnectionStateChanged: {
            if (actionSocket.connected) {
                root._flushPendingActions();
            }
        }

        parser: SplitParser {
            splitMarker: "\n"
            onRead: _data => {
                if (root._pendingActions.length === 0) {
                    actionSocket.connected = false;
                }
            }
        }
    }

    Timer {
        id: reconnectTimer
        interval: 2000
        repeat: false
        onTriggered: {
            if (root.socketPath.length > 0 && !eventSocket.connected) {
                eventSocket.connected = true;
            }
        }
    }
}
