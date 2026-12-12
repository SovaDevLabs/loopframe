import QtQuick 2.15

Item {
    id: deck
    property var previousClip
    property var currentClip
    property var nextClip
    property bool hasFrame: false
    property bool crop: false
    property real threshold: 48
    property real offset: 0
    property int pendingStep: 0
    property var pendingClip: null
    readonly property bool moving: offset !== 0 || slide.running
    signal stepRequested(int step, var target)
    signal tapped()

    function neighbor(step) { return step > 0 ? nextClip : previousClip }
    function settle(position, step) {
        pendingStep = step
        pendingClip = step ? neighbor(step) : null
        slide.to = position
        slide.duration = Math.max(100, Math.min(230, Math.round(230 * Math.abs(position - offset) / Math.max(1, height))))
        slide.start()
    }
    function advance(step) {
        if (slide.running) finish()
        if (!currentClip || !enabled) return
        if (neighbor(step)) settle(-step * height, step)
        else {
            stepRequested(step, null)
            if (offset) settle(0, 0)
        }
    }
    function reset() {
        slide.stop()
        pendingStep = 0
        pendingClip = null
        offset = 0
    }
    function finish() {
        const step = pendingStep, target = pendingClip
        reset()
        if (step) stepRequested(step, target)
    }
    onEnabledChanged: if (!enabled) reset()
    readonly property string currentKey: currentClip ? currentClip.id || "" : ""
    onCurrentKeyChanged: reset()
    NumberAnimation {
        id: slide
        target: deck
        property: "offset"
        easing.type: Easing.OutCubic
        onFinished: deck.finish()
    }
    Repeater {
        model: [-1, 0, 1]
        delegate: Rectangle {
            readonly property var clipData: modelData === 0 ? deck.currentClip :
                modelData === deck.pendingStep ? deck.pendingClip : deck.neighbor(modelData)
            y: deck.offset + modelData * deck.height
            width: deck.width
            height: deck.height
            color: "#080c0a"
            visible: !!clipData && (modelData !== 0 || !deck.hasFrame)
            Image {
                id: poster
                anchors.fill: parent
                source: parent.clipData ? parent.clipData.cover || "" : ""
                sourceSize.width: 720
                asynchronous: true
                fillMode: deck.crop ? Image.PreserveAspectCrop : Image.PreserveAspectFit
            }
            Text {
                anchors.centerIn: parent
                width: parent.width * 0.8
                visible: poster.status !== Image.Ready && !!parent.clipData && deck.moving
                text: parent.clipData ? parent.clipData.author || "" : ""
                textFormat: Text.PlainText
                horizontalAlignment: Text.AlignHCenter
                color: "#ced9c6"
                font.pixelSize: units.gu(2.4)
                elide: Text.ElideRight
            }
        }
    }
    MouseArea {
        anchors.fill: parent
        enabled: !!deck.currentClip
        property real originX
        property real originY
        property bool tracking: false
        onPressed: function(event) {
            if (slide.running) deck.finish()
            tracking = true
            originX = event.x
            originY = event.y
        }
        onPositionChanged: function(event) {
            if (!pressed || !tracking) return
            const dy = event.y - originY
            if (!deck.offset && (Math.abs(dy) < 3 || Math.abs(dy) < Math.abs(event.x - originX))) return
            const travel = deck.neighbor(dy < 0 ? 1 : -1) ? dy : dy * 0.18
            deck.offset = Math.max(-height, Math.min(height, travel))
        }
        onReleased: function(event) {
            if (!tracking) return
            tracking = false
            const dy = event.y - originY
            if (Math.abs(dy) > deck.threshold && Math.abs(dy) > Math.abs(event.x - originX))
                deck.advance(dy < 0 ? 1 : -1)
            else if (deck.offset) deck.settle(0, 0)
            else if (Math.abs(dy) < deck.threshold / 3 && Math.abs(event.x - originX) < deck.threshold / 3)
                deck.tapped()
        }
        onCanceled: {
            tracking = false
            if (deck.offset && !slide.running) deck.settle(0, 0)
        }
        onWheel: function(event) {
            if (event.angleDelta.y) deck.advance(event.angleDelta.y < 0 ? 1 : -1)
        }
    }
}
