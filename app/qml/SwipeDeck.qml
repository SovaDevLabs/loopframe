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
    property alias contentItem: strip
    readonly property alias offset: strip.y
    readonly property int revealedStep: pendingStep || (offset < 0 ? 1 : offset > 0 ? -1 : 0)
    property int pendingStep: 0
    property bool stoppingSlide: false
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
        slide.from = offset
        slide.to = position
        slide.duration = Math.max(40, Math.round(175 * Math.abs(position - offset) / Math.max(1, height)))
        slide.start()
    }
    function advance(step) {
        if (slide.running) finish()
        if (!enabled) return
        if (neighbor(step)) settle(-step * height, step)
        else {
            if (currentClip) stepRequested(step, null)
            if (offset) settle(0, 0)
        }
    }
    function reset() {
        stoppingSlide = true
        slide.stop()
        stoppingSlide = false
        pendingStep = 0
        pendingClip = null
        strip.y = 0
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
    YAnimator {
        id: slide
        target: strip
        easing.type: Easing.OutCubic
        onFinished: if (!deck.stoppingSlide) deck.finish()
    }
    Item {
        id: strip
        width: deck.width
        height: deck.height
        Repeater {
            id: pages
            model: 3
            delegate: Rectangle {
                id: card
                readonly property var row: deck.layout.cards[index]
                readonly property int step: row ? row.step : 0
                readonly property var clipData: row ? row.clip : null
                readonly property var motion: frames.item
                y: step * deck.height
                width: deck.width
                height: deck.height
                clip: true
                color: "#080c0a"
                visible: step === 0 ? !deck.hasFrame || deck.holding : !!clipData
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
                        ((card.step !== 0 && card.step === deck.revealedStep) || (card.step === 0 && deck.holding && !deck.seekTimedOut && !deck.paused))
                    readonly property int decodePriority: card.step === 0 ? (!deck.hasFrame || deck.holding ? 3 : -1) :
                        card.step === deck.revealedStep ? 3 : card.step === 1 ? 2 : 0
                    active: deck.previewsActive && !!entry && !!deck.previewQml.toString()
                    visible: !!item && item.ready
                    source: deck.previewQml
                }
                Rectangle {
                    id: fallback
                    anchors.fill: parent
                    visible: poster.status !== Image.Ready && poster.visible
                    // Unloaded covers still have a silhouette, an author and a caption
                    // that travel with this card, including a replay of the same post.
                    readonly property int tone: {
                        const key = card.clipData ? String(card.clipData.id || card.clipData.author || "") : ""
                        let hash = 0
                        for (let i = 0; i < key.length; ++i) hash = (hash * 31 + key.charCodeAt(i)) | 0
                        return (hash >>> 0) % 360
                    }
                    gradient: Gradient {
                        GradientStop { position: 0; color: Qt.hsla(fallback.tone / 360, 0.26, 0.20, 1) }
                        GradientStop { position: 1; color: "#090c0c" }
                    }
                    Column {
                        anchors.centerIn: parent
                        width: parent.width * 0.85
                        visible: !!card.clipData
                        spacing: units.gu(1)
                        Text {
                            width: parent.width
                            text: (card.clipData && card.clipData.author) || "▶"
                            textFormat: Text.PlainText
                            horizontalAlignment: Text.AlignHCenter
                            color: "#edf1ee"
                            font.pixelSize: units.gu(2.5)
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                        }
                        Text {
                            width: parent.width
                            text: (card.clipData && card.clipData.description) || ""
                            textFormat: Text.PlainText
                            horizontalAlignment: Text.AlignHCenter
                            wrapMode: Text.Wrap
                            maximumLineCount: 2
                            elide: Text.ElideRight
                            color: "#cbd1ce"
                            font.pixelSize: units.gu(1.9)
                            visible: !!text
                        }
                    }
                }
            }
        }
        // A visible edge also separates adjacent all-black frames and same-post replays.
        Rectangle { width: parent.width; height: units.gu(0.35); y: -height; color: "#a4afa8" }
        Rectangle { width: parent.width; height: units.gu(0.35); y: parent.height; color: "#a4afa8" }
    }
    MouseArea {
        id: gesture
        anchors.fill: parent
        property real originX
        property real originY
        drag.target: strip
        drag.axis: Drag.YAxis
        drag.threshold: 0
        drag.smoothed: false
        drag.minimumY: deck.nextClip ? -deck.height : -deck.height * 0.18
        drag.maximumY: deck.previousClip ? deck.height : deck.height * 0.18
        preventStealing: true
        property bool tracking: false
        property bool primed: false
        onPressed: function(event) {
            if (slide.running) deck.finish()
            primed = false
            tracking = true
            originX = event.x
            originY = event.y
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
    Connections {
        target: gesture
        enabled: gesture.tracking && !gesture.primed
        // Qt 5 takes the grab on the first move and moves its drag target on the
        // second. Apply that first displacement as well, even for one-event flicks.
        function onPositionChanged(event) {
            const delta = event.y - gesture.originY
            if (!delta || Math.abs(delta) < Math.abs(event.x - gesture.originX)) return
            strip.y = Math.max(gesture.drag.minimumY, Math.min(gesture.drag.maximumY, delta))
            gesture.primed = true
        }
    }
}
