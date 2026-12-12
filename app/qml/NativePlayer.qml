import QtQuick 2.15
import QtMultimedia 5.15

Item {
    id: root

    property url source
    property bool active: true
    property bool paused: false
    property bool muted: false
    property bool synchronizing: false
    property bool fillFrame: false
    readonly property bool useGstreamer: Qt.application.arguments.indexOf("--gstreamer") !== -1
    property string codec: ""
    signal firstFrame(int pixelWidth, int pixelHeight)
    readonly property var currentSession: session.item && !session.item.retiring &&
                                          session.item.openedSource.toString() === source.toString() ? session.item : null
    readonly property int position: currentSession ? Math.max(0, currentSession.player.position) : 0
    readonly property int duration: currentSession ? currentSession.durationMs : 0
    readonly property size frameSize: currentSession ? currentSession.frameSize : Qt.size(0, 0)
    readonly property bool seekable: !!currentSession && currentSession.player.seekable
    readonly property bool playing: !!currentSession && currentSession.player.playbackState === MediaPlayer.PlayingState
    readonly property bool hasFrame: !!currentSession && currentSession.frameSeen
    readonly property bool loading: !!source.toString() && active && !paused && !problem &&
                                    (!hasFrame || currentSession.player.status === MediaPlayer.Stalled)
    readonly property string problem: failedSource && failedSource === source.toString() ? failureMessage : ""
    property string failedSource: ""
    property string failureMessage: ""

    function updatePlayback() {
        if (currentSession)
            currentSession.updatePlayback()
    }

    function queueSelection() { selectSource.restart() }
    function seek(ms) {
        if (seekable && duration > 0)
            currentSession.player.seek(Math.max(0, Math.min(ms, duration - 1)))
    }

    onSourceChanged: {
        if (failedSource !== source.toString()) failedSource = ""
        Qt.callLater(queueSelection)
    }
    onActiveChanged: { Qt.callLater(updatePlayback); if (active) Qt.callLater(queueSelection) }
    onPausedChanged: Qt.callLater(updatePlayback)
    Component.onCompleted: Qt.callLater(queueSelection)

    Timer {
        id: selectSource
        interval: 60
        onTriggered: {
            if (session.item) {
                if (root.useGstreamer) {
                    session.item.selectGstreamerSource()
                    return
                }
                if (session.item.retiring || (root.currentSession && !session.item.failed)) return
                session.item.detachVideo()
                stopRetired.start()
            } else if (root.active && root.source.toString() && !root.problem) {
                session.active = true
            }
        }
    }

    Timer {
        id: stopRetired
        interval: 120
        onTriggered: {
            const old = session.item
            if (!old) return
            // The QtUbuntu sink is shared with the render thread. Detach it
            // before stopping the decoder, and leave the D-Bus player alive
            // until the stop has drained. Clearing the media URL here would
            // run setupSurface() again and can restart the retiring decoder.
            if (!old.backendLost) old.player.stop()
            drain.interval = old.frameSeen ? 200 : 650
            drain.start()
        }
    }

    Timer {
        id: drain
        onTriggered: {
            session.active = false
            selectSource.restart()
        }
    }

    Loader {
        id: session
        anchors.fill: parent
        active: false
        sourceComponent: Item {
            id: surface
            property alias player: media
            readonly property size frameSize: Qt.size(output.sourceRect.width, output.sourceRect.height)
            property bool failed: false
            property bool backendLost: false
            property bool frameSeen: false
            property bool retiring: false
            property int durationMs: 0
            property url openedSource

            function selectGstreamerSource() {
                // Keep the Qt video surface attached throughout the playbin's
                // source change, including while the next file is downloading.
                if (!root.source.toString() || !root.active || root.problem) {
                    if (media.playbackState === MediaPlayer.PlayingState) media.pause()
                    return
                }
                if (root.currentSession === surface && !failed) {
                    updatePlayback()
                    return
                }
                const retrySameFile = media.source.toString() === root.source.toString()
                frameSeen = false
                failed = false
                durationMs = 0
                repeatLocal.stop()
                if (retrySameFile) media.stop()
                openedSource = root.source
                media.source = openedSource
                Qt.callLater(updatePlayback)
            }

            function detachVideo() {
                retiring = true
                repeatLocal.stop()
                output.visible = false
                output.source = null
            }

            function fail(message, lost) {
                if (root.currentSession !== surface || failed) return
                failed = true
                backendLost = lost
                root.failureMessage = message
                root.failedSource = openedSource.toString()
                Qt.callLater(root.queueSelection)
            }

            function updatePlayback() {
                if (retiring || failed || !media.source.toString() || openedSource.toString() !== root.source.toString())
                    return
                if (root.active && !root.paused)
                    media.play()
                else if (media.playbackState === MediaPlayer.PlayingState)
                    media.pause()
            }

            function refreshDuration() {
                if (retiring || failed) return
                // AAL can emit durationChanged from its duration getter.
                durationMs = Math.max(0, media.duration)
                if (durationMs && !frameSeen && media.playbackState !== MediaPlayer.PlayingState)
                    updatePlayback()
            }

            function canRepeatLocally() {
                return !root.useGstreamer && !retiring && !failed && root.active && !root.paused && root.currentSession === surface &&
                       openedSource.toString().startsWith("file:") && media.seekable &&
                       media.playbackState === MediaPlayer.PlayingState && durationMs >= 600
            }

            function scheduleRepeat() {
                repeatLocal.stop()
                if (!canRepeatLocally()) return
                const remaining = durationMs - media.position
                if (remaining > 0 && remaining <= 600) {
                    // Seek in the final video frame, before media-hub tears down the GL sink at EOS.
                    repeatLocal.interval = Math.max(1, remaining - 25)
                    repeatLocal.start()
                }
            }

            function checkFrame() {
                if (!retiring && !failed && !frameSeen && openedSource.toString() === root.source.toString() &&
                        output.sourceRect.width > 0 && output.sourceRect.height > 0 && media.position > 0) {
                    frameSeen = true
                    root.firstFrame(output.sourceRect.width, output.sourceRect.height)
                }
            }

            Component.onCompleted: {
                openedSource = root.source
                media.source = openedSource
                Qt.callLater(updatePlayback)
            }

            MediaPlayer {
                id: media
                autoPlay: false
                autoLoad: false
                muted: root.muted || surface.retiring || surface.openedSource.toString() !== root.source.toString()
                notifyInterval: root.synchronizing ? 50 : 250
                loops: MediaPlayer.Infinite
                // An asynchronous media-hub preroll can pause after play().
                onDurationChanged: Qt.callLater(surface.refreshDuration)
                onPlaybackStateChanged: {
                    if (!surface.retiring && playbackState === MediaPlayer.PlayingState && (!root.active || root.paused))
                        Qt.callLater(surface.updatePlayback)
                }
                onPositionChanged: { surface.checkFrame(); surface.scheduleRepeat() }
                onError: {
                    if (surface.retiring || !source.toString() || error === MediaPlayer.NoError)
                        return
                    const lost = error === MediaPlayer.ServiceMissing
                    const message = lost ? "Системный видеоплеер недоступен. Повторите попытку." :
                                    error === MediaPlayer.FormatError ? "Плеер не поддерживает формат ролика." :
                                    error === MediaPlayer.AccessDenied ? "Сервер отклонил запрос к видео." :
                                    "Не удалось воспроизвести ролик."
                    surface.fail(message, lost)
                }
            }

            VideoOutput {
                id: output
                anchors.fill: parent
                source: media
                fillMode: root.fillFrame ? VideoOutput.PreserveAspectCrop : VideoOutput.PreserveAspectFit
                onSourceRectChanged: surface.checkFrame()
            }

            Timer {
                id: repeatLocal
                onTriggered: {
                    if (surface.canRepeatLocally() && surface.durationMs - media.position <= 600)
                        media.seek(0)
                }
            }

            Timer {
                readonly property bool localFile: surface.openedSource.toString().startsWith("file:")
                interval: surface.frameSeen ? 18000 : root.codec === "hevc" ?
                              (localFile ? 4500 : 7000) : (localFile ? 9000 : 15000)
                running: !surface.retiring && root.loading
                onTriggered: surface.fail(surface.frameSeen ? "Видео долго буферизуется." :
                                         "Видео не начало воспроизводиться.", false)
            }
        }
    }
}
