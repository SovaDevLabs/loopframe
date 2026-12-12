// qmlscene -I /path/to/imports motionpreview-check.qml --video=file:///path/to/moving.mp4 --out=/tmp/frames
import QtQuick 2.15
import QtQuick.Window 2.15
import Loopframe.Player 1.0

Window {
    id: view
    visible: true
    width: 360; height: 480
    color: "#203020"
    function argument(prefix) {
        const args = Qt.application.arguments
        for (let i=0; i<args.length; ++i) if(args[i].indexOf(prefix)===0) return args[i].slice(prefix.length)
        return ""
    }
    property string input: argument("--video=")
    property string out: argument("--out=")
    property int step: 0
    property int pausedAt: -1
    property double pausedSince: 0
    function fail(message) { console.log("PREVIEW_FAIL", message); Qt.exit(2) }
    function grab(name, done) {
        view.contentItem.grabToImage(function(image) {
            if(!image.saveToFile(out + "/" + name + ".png")) fail("capture")
            else done()
        })
    }
    MotionPreview { id: preview; anchors.fill: parent; source: view.input }
    Timer {
        interval: 25; repeat: true; running: true
        onTriggered: {
            if (view.step===0 && preview.bufferedFrames>=4) {
                if (!preview.ready || preview.position!==0 || preview.frameIndex!==0) {view.fail("first frame");return}
                view.step=1
                view.grab("first", function(){preview.running=true;view.step=2})
            } else if (view.step===2 && preview.frameIndex>=3) {
                preview.running=false
                view.pausedAt=preview.position
                view.pausedSince=Date.now()
                view.step=3
                view.grab("moving",function(){view.step=4})
            } else if (view.step===4 && Date.now()-view.pausedSince>=300) {
                if(preview.position!==view.pausedAt || preview.position<=0) {view.fail("pause");return}
                preview.rewind()
                if(preview.position!==0 || preview.frameIndex!==0) {view.fail("rewind");return}
                console.log("PREVIEW_PASS",preview.bufferedFrames,"frames; paused at",view.pausedAt)
                Qt.quit()
            }
        }
    }
    Timer { interval: 12000; running:true; onTriggered: view.fail("deadline") }
}
