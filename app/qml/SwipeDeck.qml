import QtQuick 2.15
import QtQuick.Window 2.15

Item {
    id: deck
    property var previousClip
    property var currentClip
    property var nextClip
    property bool hasFrame: false
    property int playbackPosition: 0
    property int playbackDuration: 0
    property bool playbackSeekable: false
    property bool paused: false
    property var preparedMedia: ({})
    property url previewQml
    property bool previewsActive: false
    property bool crop: false
    property real threshold: 48
    property real offset: 0
    property int pendingStep: 0
    property var pendingClip: null
    property var layout: ({center: 1, cards: []})
    property int preferredSlot: -1
    property string heldKey: ""
    property int lastMainPosition: -1
    property bool seekIssued: false
    property bool seekTimedOut: false
    readonly property bool holding: !!heldKey && heldKey === currentKey
    property bool reportedPreview: false
    readonly property var centerCard: pages.count === 3 ? pages.itemAt(layout.center) : null
    readonly property bool currentPreviewReady: previewsActive && !!currentKey &&
        !!centerCard && !!centerCard.clipData && centerCard.clipData.id === currentKey && centerCard.visible &&
        !!centerCard.motion && centerCard.motion.ready && (!hasFrame || holding)
    readonly property bool awaitingPresentation: !reportedPreview && currentPreviewReady
    readonly property bool moving: offset !== 0 || slide.running
    signal stepRequested(int step, var target)
    signal tapped()
    signal previewPresented(int frame, int position)
    signal catchUpRequested(int position)

    function neighbor(step) { return step > 0 ? nextClip : previousClip }
    function syncCards() {
        const old = layout.cards
        let center = layout.center
        if (preferredSlot >= 0 && currentKey && old[preferredSlot] && old[preferredSlot].clip &&
                old[preferredSlot].clip.id === currentKey) {
            center = preferredSlot
        } else if (currentKey && (!old[center] || !old[center].clip || old[center].clip.id !== currentKey)) {
            for (let i = 0; i < old.length; ++i)
                if (old[i].clip && old[i].clip.id === currentKey) { center = i; break }
        }
        const cards = []
        for (let step = -1; step <= 1; ++step) {
            const clip = !step ? currentClip : pendingStep === step ? pendingClip : neighbor(step)
            cards[(center + step + 3) % 3] = {step: step, clip: clip || null}
        }
        layout = {center: center, cards: cards}
    }
    function releaseWhenCaughtUp() {
        if (!holding || !hasFrame || paused || !centerCard || !centerCard.clipData || centerCard.clipData.id !== currentKey) return
        const motion = centerCard.motion
        if (!motion || !motion.ready) { heldKey = ""; return }
        const end = playbackDuration > 0 ? Math.max(0, playbackDuration - 80) : Infinity
        const goal = Math.min(motion.position, end)
        // The small tolerance is less than one displayed intro frame. For
        // short loops Qt can skip reporting the final timestamp entirely.
        if (playbackPosition + 40 >= goal ||
                (playbackDuration > 0 && lastMainPosition > playbackDuration - 250 && playbackPosition < lastMainPosition)) {
            heldKey = ""
        } else if (playbackSeekable && playbackDuration > 0 && !seekIssued && goal - playbackPosition > 120) {
            seekIssued = true
            // While the asynchronous seek arrives the intro keeps advancing.
            // Lead it by less than one intro frame, and never seek to EOS.
            catchUpRequested(Math.min(goal + 60, end))
        }
        lastMainPosition = playbackPosition
    }
    onHasFrameChanged: releaseWhenCaughtUp()
    onPlaybackPositionChanged: releaseWhenCaughtUp()
    onPlaybackDurationChanged: releaseWhenCaughtUp()
    onPlaybackSeekableChanged: releaseWhenCaughtUp()
    onPausedChanged: if (!paused) releaseWhenCaughtUp()
    Timer {
        interval: 400
        running: deck.holding && deck.hasFrame && deck.seekIssued && !deck.seekTimedOut && !deck.paused
        // On backends that acknowledge a seek late, hold the last intro frame
        // and let the one audio/video player catch up through normal playback.
        onTriggered: { deck.seekTimedOut = true; deck.releaseWhenCaughtUp() }
    }
    Connections {
        id: presentation
        target: deck.Window.window
        enabled: deck.awaitingPresentation
        property string renderingKey: ""
        function onAfterAnimating() { renderingKey = deck.currentKey }
        function onFrameSwapped() {
            if (renderingKey && renderingKey === deck.currentKey && deck.awaitingPresentation) {
                deck.reportedPreview = true
                deck.previewPresented(deck.centerCard.motion.frameIndex, deck.centerCard.motion.position)
            }
        }
    }
    onAwaitingPresentationChanged: if (!awaitingPresentation) presentation.renderingKey = ""
    onPreviousClipChanged: Qt.callLater(syncCards)
    onCurrentClipChanged: Qt.callLater(syncCards)
    onNextClipChanged: Qt.callLater(syncCards)
    Component.onCompleted: syncCards()
    function settle(position, step) {
        pendingStep = step
        pendingClip = step ? neighbor(step) : null
        syncCards()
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
        const slot = (layout.center + step + 3) % 3
        reset()
        if (step) {
            preferredSlot = slot
            heldKey = target && target.id !== currentKey && previewsActive ? target.id : ""
            lastMainPosition = -1
            seekIssued = false
            seekTimedOut = false
            reportedPreview = false
            stepRequested(step, target)
            syncCards()
            preferredSlot = -1
            if (heldKey !== currentKey) heldKey = ""
            releaseWhenCaughtUp()
        } else {
            syncCards()
            for (let i = 0; i < pages.count; ++i) {
                const neighbor = pages.itemAt(i)
                if (neighbor && neighbor.step && neighbor.motion) neighbor.motion.rewind()
            }
        }
    }
    onEnabledChanged: if (!enabled) { reset(); heldKey = "" }
    readonly property string currentKey: currentClip ? currentClip.id || "" : ""
    onCurrentKeyChanged: {
        reset()
        reportedPreview = false
        if (heldKey !== currentKey) heldKey = ""
    }
    NumberAnimation {
        id: slide
        target: deck
        property: "offset"
        easing.type: Easing.OutCubic
        onFinished: deck.finish()
    }
    Repeater {
        id: pages
        model: 3
        delegate: Rectangle {
            id: card
            readonly property var row: deck.layout.cards[index]
            readonly property int step: row ? row.step : 0
            readonly property var clipData: row ? row.clip : null
            readonly property var motion: frames.item
            y: deck.offset + step * deck.height
            width: deck.width
            height: deck.height
            clip: true
            color: "#080c0a"
            visible: !!clipData && (step !== 0 || !deck.hasFrame || deck.holding)
            onStepChanged: {
                // A promoted slot retains the exact displayed frame. A former
                // center starts at time zero when revealed as a neighbor again.
                if (step !== 0 && motion) motion.rewind()
            }
            Image {
                id: poster
                anchors.fill: parent
                source: parent.clipData ? parent.clipData.cover || "" : ""
                sourceSize.width: 720
                asynchronous: true
                fillMode: deck.crop ? Image.PreserveAspectCrop : Image.PreserveAspectFit
                visible: !card.motion || !card.motion.ready
            }
            Loader {
                id: frames
                anchors.fill: parent
                property var entry: card.clipData ? deck.preparedMedia[card.clipData.id] : null
                readonly property url mediaUrl: entry ? entry.url : ""
                readonly property bool cropVideo: deck.crop
                readonly property bool animate: deck.previewsActive &&
                    (card.step * deck.offset < 0 || (card.step === 0 && deck.holding && !deck.seekTimedOut && !deck.paused))
                active: deck.previewsActive && !!entry && !!deck.previewQml.toString()
                visible: !!item && item.ready
                source: deck.previewQml
            }
            Text {
                anchors.centerIn: parent
                width: parent.width * 0.8
                visible: poster.visible && poster.status !== Image.Ready && !!parent.clipData && deck.moving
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
