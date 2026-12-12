// Run with three different local file URLs (--current=, --previous=, --next=).
// Use moving clips of at least two seconds at 24–30 fps. Copies of one fixture work.
import QtQuick 2.15
import QtQuick.Window 2.15
import Loopframe.Player 1.0

Window {
    id: view
    width: 280; height: 460; visible: true
    property double requested: 0
    property int firstMs: -1
    property int movementMs: -1
    property int displayed: 0
    property int lastPts: -1

    function argument(prefix) {
        const args = Qt.application.arguments
        for (let i = 0; i < args.length; ++i)
            if (args[i].indexOf(prefix) === 0) return args[i].slice(prefix.length)
        return ""
    }

    MotionPreview {
        id: current; anchors.fill: parent; priority: 2
        onProgressChanged: if (ready && !view.requested) {
            view.requested = Date.now()
            next.source = view.argument("--next=")
        }
    }
    MotionPreview { id: previous; anchors.fill: parent; priority: 0 }
    MotionPreview {
        id: next; anchors.fill: parent; priority: 3; running: true
        onProgressChanged: {
            if (ready && view.firstMs < 0) view.firstMs = Date.now() - view.requested
            if (bufferedFrames >= 4 && view.movementMs < 0) view.movementMs = Date.now() - view.requested
        }
    }
    Component.onCompleted: {
        current.source = argument("--current=")
        previous.source = argument("--previous=")
    }
    onFrameSwapped: {
        if (!next.ready || next.position === lastPts) return
        if (next.position < lastPts) { console.log("PREVIEW_QUEUE_FAIL backwards PTS"); Qt.exit(2); return }
        ++displayed
        lastPts = next.position
        if (lastPts >= 1850) {
            console.log("PREVIEW_QUEUE", "first ms", firstMs, "4 frames ms", movementMs,
                        "prepared", next.bufferedFrames, "shown", displayed, "last PTS", lastPts)
            Qt.exit(next.bufferedFrames >= 45 && displayed >= 40 && movementMs >= firstMs ? 0 : 3)
        }
    }
    Timer { interval: 14000; running: true; onTriggered: {console.log("PREVIEW_QUEUE_FAIL deadline"); Qt.exit(4)} }
}
