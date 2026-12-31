import QtQuick
import QtQuick.Layouts
import "../components"
import "../services"

IslandPill {
    id: root

    property var widgetConfig: ({})
    property string screenName: ""
    property var shellState: null

    property string activeTab: "today"

    readonly property string widgetId: (widgetConfig && widgetConfig.id) ? String(widgetConfig.id) : "ai-usage"
    readonly property bool popoverOpen: Boolean(
        shellState && shellState.activePopoverId === root.widgetId && shellState.activePopoverScreen === root.screenName
    )

    readonly property var currentPeriod: {
        if (!AiUsageService.periods) return null;
        return AiUsageService.periods[activeTab] || null;
    }

    readonly property color statusColor: {
        if (AiUsageService.statusClass === "critical") return Theme.danger;
        if (AiUsageService.statusClass === "warning") return Theme.warning;
        if (AiUsageService.statusClass === "unavailable") return Theme.textMuted;
        return Theme.accent;
    }

    readonly property string stampText: {
        if (AiUsageService.loading && !AiUsageService.available) return "loading…";
        if (!AiUsageService.available) return "unavailable";
        const base = AiUsageService.updated ? ("updated " + AiUsageService.updated) : "updated";
        if (AiUsageService.loading) return base + " (refreshing…)";
        if (AiUsageService.cached) return base + " (cached)";
        if (AiUsageService.stale) return base + " (stale)";
        return base;
    }

    function severityColor(sev: string): color {
        if (sev === "critical") return Theme.danger;
        if (sev === "warning") return Theme.warning;
        return Theme.success;
    }

    hovered: aiMouse.containsMouse
    active: popoverOpen

    RowLayout {
        spacing: 5

        Text {
            text: "󰚩"
            color: root.statusColor
            font.family: Theme.fontFamily
            font.pixelSize: Theme.iconSize
            renderType: Text.NativeRendering
        }

        Text {
            text: AiUsageService.text
            textFormat: Text.PlainText
            color: AiUsageService.statusClass === "normal" ? Theme.text : root.statusColor
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontSize
            renderType: Text.NativeRendering
        }
    }

    MouseArea {
        id: aiMouse
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        cursorShape: Qt.PointingHandCursor
        onClicked: mouse => {
            if (mouse.button === Qt.RightButton) {
                AiUsageService.refresh();
            } else if (root.shellState) {
                root.shellState.togglePopover(root.widgetId, root.screenName, "ai-usage");
            }
        }
    }

    AnchoredPopover {
        id: aiPopover
        anchorItem: root
        visible: root.popoverOpen
        onDismissed: {
            if (root.shellState) root.shellState.closePopover(root.widgetId, root.screenName);
        }

        ColumnLayout {
            width: 430
            spacing: 10

            // Header
            RowLayout {
                Layout.fillWidth: true

                Text {
                    Layout.fillWidth: true
                    text: "󰚩 AI Usage"
                    color: Theme.accent
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize + 2
                    font.weight: Font.DemiBold
                }

                Text {
                    text: root.stampText
                    textFormat: Text.PlainText
                    color: (AiUsageService.cached || AiUsageService.stale) ? Theme.warning : Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize - 2
                }
            }

            // Period tabs
            RowLayout {
                Layout.fillWidth: true
                spacing: 4

                Repeater {
                    model: [
                        { key: "today", label: "Today" },
                        { key: "week", label: "Week" },
                        { key: "month", label: "Month" },
                        { key: "all", label: "All-time" }
                    ]

                    delegate: Rectangle {
                        required property var modelData
                        readonly property bool selected: root.activeTab === modelData.key
                        Layout.fillWidth: true
                        implicitHeight: 28
                        radius: Theme.radius - 2
                        color: selected
                            ? Theme.accent
                            : (tabMouse.containsMouse ? Theme.surfaceHover : Theme.surfaceElevated)

                        Text {
                            anchors.centerIn: parent
                            text: modelData.label
                            color: selected ? Theme.accentForeground : Theme.text
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSize - 2
                            font.weight: selected ? Font.DemiBold : Font.Normal
                        }

                        MouseArea {
                            id: tabMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.activeTab = modelData.key
                        }
                    }
                }
            }

            // Hero KPI card
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: heroCol.implicitHeight + 20
                radius: Theme.radius
                color: Theme.surfaceElevated
                border.width: 1
                border.color: Theme.border

                ColumnLayout {
                    id: heroCol
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 8

                    RowLayout {
                        Layout.fillWidth: true

                        Text {
                            Layout.fillWidth: true
                            text: root.currentPeriod ? String(root.currentPeriod.short || "") : root.activeTab.toUpperCase()
                            textFormat: Text.PlainText
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSize - 2
                            font.weight: Font.DemiBold
                        }

                        Text {
                            readonly property int agentCount: (root.currentPeriod && Array.isArray(root.currentPeriod.agents))
                                ? root.currentPeriod.agents.length
                                : 0
                            text: root.currentPeriod
                                ? (agentCount > 0 ? (agentCount + (agentCount === 1 ? " agent" : " agents")) : "no activity")
                                : (AiUsageService.loading ? "loading" : "unavailable")
                            textFormat: Text.PlainText
                            color: Theme.accentSecondary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSize - 2
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 2

                            Text {
                                text: root.currentPeriod ? String(root.currentPeriod.costFormatted || "$0.00") : "--"
                                textFormat: Text.PlainText
                                color: Theme.text
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSize + 8
                                font.weight: Font.Bold
                            }

                            Text {
                                text: root.currentPeriod ? "Estimated USD spend" : "ccusage unavailable"
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSize - 3
                            }
                        }

                        ColumnLayout {
                            Layout.alignment: Qt.AlignRight
                            spacing: 2

                            Text {
                                Layout.alignment: Qt.AlignRight
                                text: root.currentPeriod ? String(root.currentPeriod.tokensFormatted || "0") : "--"
                                textFormat: Text.PlainText
                                color: Theme.accentSecondary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSize + 8
                                font.weight: Font.Bold
                            }

                            Text {
                                Layout.alignment: Qt.AlignRight
                                text: "Total tokens"
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSize - 3
                            }
                        }
                    }

                    // Segmented token breakdown bar + legend
                    ColumnLayout {
                        Layout.fillWidth: true
                        visible: Boolean(
                            root.currentPeriod
                            && Array.isArray(root.currentPeriod.breakdownSegments)
                            && root.currentPeriod.breakdownSegments.length > 0
                        )
                        spacing: 5

                        Rectangle {
                            id: segTrack
                            Layout.fillWidth: true
                            implicitHeight: 7
                            radius: 3.5
                            color: Theme.background
                            clip: true

                            Row {
                                anchors.fill: parent
                                spacing: 1

                                Repeater {
                                    model: (root.currentPeriod && root.currentPeriod.breakdownSegments)
                                        ? root.currentPeriod.breakdownSegments
                                        : []

                                    delegate: Rectangle {
                                        required property var modelData
                                        height: segTrack.height
                                        width: Math.max(modelData.fraction > 0 ? 2 : 0, segTrack.width * Number(modelData.fraction || 0))
                                        color: String(modelData.color || Theme.accent)
                                    }
                                }
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            Repeater {
                                model: (root.currentPeriod && root.currentPeriod.breakdownSegments)
                                    ? root.currentPeriod.breakdownSegments
                                    : []

                                delegate: RowLayout {
                                    required property var modelData
                                    spacing: 4

                                    Rectangle {
                                        width: 7
                                        height: 7
                                        radius: 3.5
                                        color: String(modelData.color || Theme.accent)
                                    }

                                    Text {
                                        text: String(modelData.label || "") + " " + String(modelData.formatted || "")
                                        textFormat: Text.PlainText
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontSize - 3
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // By Agent section
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 6

                Text {
                    text: "By Agent (" + (root.currentPeriod ? String(root.currentPeriod.label || "") : root.activeTab) + ")"
                    textFormat: Text.PlainText
                    color: Theme.text
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize - 1
                    font.weight: Font.DemiBold
                }

                Text {
                    visible: !root.currentPeriod || !Array.isArray(root.currentPeriod.agents) || root.currentPeriod.agents.length === 0
                    text: root.currentPeriod ? "No agent activity in this period." : "Usage history unavailable."
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize - 2
                }

                Flickable {
                    Layout.fillWidth: true
                    visible: Boolean(root.currentPeriod && Array.isArray(root.currentPeriod.agents) && root.currentPeriod.agents.length > 0)
                    Layout.preferredHeight: Math.min(130, agentList.implicitHeight)
                    contentWidth: width
                    contentHeight: agentList.implicitHeight
                    clip: true

                    ColumnLayout {
                        id: agentList
                        width: parent.width
                        spacing: 5

                        Repeater {
                            model: (root.currentPeriod && root.currentPeriod.agents) ? root.currentPeriod.agents : []

                            delegate: RowLayout {
                                required property var modelData
                                Layout.fillWidth: true
                                spacing: 8

                                Rectangle {
                                    width: 7
                                    height: 7
                                    radius: 3.5
                                    color: String(modelData.color || Theme.accent)
                                }

                                Text {
                                    Layout.preferredWidth: 88
                                    text: String(modelData.agent || "unknown")
                                    textFormat: Text.PlainText
                                    color: Theme.text
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontSize - 2
                                    elide: Text.ElideRight
                                }

                                Rectangle {
                                    Layout.fillWidth: true
                                    implicitHeight: 6
                                    radius: 3
                                    color: Theme.background

                                    Rectangle {
                                        height: parent.height
                                        radius: parent.radius
                                        width: Math.max(modelData.share > 0 ? 4 : 0, parent.width * Number(modelData.share || 0))
                                        color: String(modelData.color || Theme.accent)
                                    }
                                }

                                Text {
                                    Layout.preferredWidth: 34
                                    horizontalAlignment: Text.AlignRight
                                    text: String(modelData.sharePercent || "0%")
                                    textFormat: Text.PlainText
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontSize - 2
                                }

                                Text {
                                    Layout.preferredWidth: 64
                                    horizontalAlignment: Text.AlignRight
                                    text: String(modelData.costFormatted || "$0.00")
                                    textFormat: Text.PlainText
                                    color: Theme.text
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontSize - 2
                                    font.weight: Font.DemiBold
                                }

                                Text {
                                    Layout.preferredWidth: 48
                                    horizontalAlignment: Text.AlignRight
                                    text: String(modelData.tokensFormatted || "0")
                                    textFormat: Text.PlainText
                                    color: Theme.accentSecondary
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontSize - 2
                                }
                            }
                        }
                    }
                }
            }

            // Provider Quotas section
            ColumnLayout {
                Layout.fillWidth: true
                visible: Array.isArray(AiUsageService.quotas) && AiUsageService.quotas.length > 0
                spacing: 6

                Text {
                    text: "Provider Quotas"
                    color: Theme.text
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize - 1
                    font.weight: Font.DemiBold
                }

                Flickable {
                    Layout.fillWidth: true
                    Layout.preferredHeight: Math.min(180, quotaList.implicitHeight)
                    contentWidth: width
                    contentHeight: quotaList.implicitHeight
                    clip: true

                    ColumnLayout {
                        id: quotaList
                        width: parent.width
                        spacing: 8

                        Repeater {
                            model: AiUsageService.quotas

                            delegate: ColumnLayout {
                                required property var modelData
                                Layout.fillWidth: true
                                spacing: 4

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6

                                    Text {
                                        text: String(modelData.provider || "Unknown")
                                        textFormat: Text.PlainText
                                        color: Theme.accentTertiary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontSize - 2
                                        font.weight: Font.DemiBold
                                    }

                                    Text {
                                        visible: Boolean(modelData.plan)
                                        text: String(modelData.plan || "")
                                        textFormat: Text.PlainText
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontSize - 3
                                    }
                                }

                                Repeater {
                                    model: Array.isArray(modelData.metrics) ? modelData.metrics : []

                                    delegate: RowLayout {
                                        required property var modelData
                                        readonly property color metricCol: root.severityColor(String(modelData.severity || "normal"))
                                        Layout.fillWidth: true
                                        spacing: 8

                                        Text {
                                            Layout.preferredWidth: 74
                                            text: String(modelData.label || "")
                                            textFormat: Text.PlainText
                                            color: Theme.text
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontSize - 2
                                            elide: Text.ElideRight
                                        }

                                        Rectangle {
                                            Layout.fillWidth: true
                                            implicitHeight: 6
                                            radius: 3
                                            color: Theme.background

                                            Rectangle {
                                                height: parent.height
                                                radius: parent.radius
                                                width: Math.max(0, Math.min(parent.width, parent.width * Number(modelData.fraction || 0)))
                                                color: metricCol
                                            }
                                        }

                                        Text {
                                            Layout.preferredWidth: 36
                                            horizontalAlignment: Text.AlignRight
                                            text: String(modelData.pctFormatted || "0%")
                                            textFormat: Text.PlainText
                                            color: metricCol
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontSize - 2
                                            font.weight: Font.DemiBold
                                        }

                                        Text {
                                            Layout.preferredWidth: 94
                                            horizontalAlignment: Text.AlignRight
                                            text: String(modelData.resetText || "")
                                            textFormat: Text.PlainText
                                            color: Theme.textMuted
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontSize - 3
                                            elide: Text.ElideRight
                                        }
                                    }
                                }

                                RowLayout {
                                    visible: Boolean(modelData.credits)
                                    spacing: 6

                                    Text {
                                        text: modelData.credits ? ("󰁯 " + String(modelData.credits.label || "")) : ""
                                        textFormat: Text.PlainText
                                        color: Theme.accentSecondary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontSize - 3
                                    }

                                    Text {
                                        visible: Boolean(modelData.credits && modelData.credits.expires)
                                        text: modelData.credits ? String(modelData.credits.expires || "") : ""
                                        textFormat: Text.PlainText
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontSize - 3
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // Footer actions
            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Rectangle {
                    visible: AiUsageService.tuiCmd.length > 0
                    Layout.fillWidth: true
                    implicitHeight: 28
                    radius: Theme.radius - 2
                    color: tuiMouse.containsMouse ? Theme.surfaceHover : Theme.surfaceElevated
                    border.width: 1
                    border.color: Theme.border

                    Text {
                        anchors.centerIn: parent
                        text: "󰆍 tokscale TUI"
                        color: Theme.text
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 2
                    }

                    MouseArea {
                        id: tuiMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (root.shellState) root.shellState.closePopover(root.widgetId, root.screenName);
                            AiUsageService.openTui();
                        }
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: 28
                    radius: Theme.radius - 2
                    color: refreshMouse.containsMouse ? Theme.accentSecondary : Theme.accent

                    Text {
                        anchors.centerIn: parent
                        text: AiUsageService.loading ? "Refreshing…" : "󰑐 Refresh"
                        color: Theme.accentForeground
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 2
                        font.weight: Font.DemiBold
                    }

                    MouseArea {
                        id: refreshMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        enabled: !AiUsageService.loading
                        cursorShape: Qt.PointingHandCursor
                        onClicked: AiUsageService.refresh()
                    }
                }
            }
        }
    }
}
