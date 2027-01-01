import QtQuick
import Quickshell
import "widgets"

ShellRoot {
    id: root

    property var quotas: []
    property var counts: []

    Component.onCompleted: {
        quotas = JSON.parse('[{"metrics":[{"label":"5h"},{"label":"Weekly"}]},{"metrics":[{"label":"Credits"}]},{}]');
        Qt.callLater(() => {
            console.log("quota rows: " + counts.join(","));
            Qt.quit();
        });
    }

    Item {
        Repeater {
            model: root.quotas

            delegate: AiUsageWidget.QuotaMetricList {
                required property var modelData
                metrics: modelData.metrics
                Component.onCompleted: root.counts.push(rowCount)
            }
        }
    }
}
