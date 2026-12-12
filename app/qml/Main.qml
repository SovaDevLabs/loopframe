import QtQuick 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15
import QtQuick.Window 2.15
import QtSystemInfo 5.0
import Lomiri.Components 1.3 as Lomiri
import Lomiri.Content 1.1
import io.thp.pyotherside 1.5
import "Library.js" as Library
import "FeedQueue.js" as FeedQueue
import "Links.js" as Links

ApplicationWindow {
    id: app
    width: units.gu(46)
    height: units.gu(88)
    visibility: viewing && !commentsOpen ? Window.FullScreen : Window.Maximized
    // QtUbuntu LowChromeWindowHint makes the focused Mir surface cover the Lomiri indicator bar.
    flags: Qt.Window | (viewing && !commentsOpen ? 0x00800000 : 0)
    color: "#111813"
    title: "Loopframe"

    readonly property real gu: units.gu(1)
    property string page: "feed"
    property string inboxReturn: "feed"
    property bool resumeInboxAfterLogin: false
    property bool commentsOpen: false
    property int profileIndex: -1
    property bool profileAdvancePending: false
    property bool profileDirty: false
    property var refreshedProfileClip: null
    readonly property var selectedProfileClip: profileIndex >= 0 ? profilePanel.clips[profileIndex] : null
    readonly property string profileSection: profilePanel.kind === "likes" ? "Понравившиеся" :
                                             profilePanel.kind === "bookmarks" ? "Закладки" : "Мои видео"
    property var feedState: FeedQueue.empty()
    property var publicReserve: []
    property var direct: null
    property int creatorIndex: -1
    property var creatorClips: []
    property string creatorHandle: ""
    property string creatorReturn: "feed"
    property int creatorRequest: 0
    property bool creatorBusy: false
    property string creatorError: ""
    property bool creatorReady: false
    property var saved: []
    property var current: page === "feed" ? feedState.clips[feedState.index] || null :
                          page === "accountClip" ? (refreshedProfileClip && selectedProfileClip &&
                              refreshedProfileClip.id === selectedProfileClip.id ? refreshedProfileClip : selectedProfileClip) :
                          page === "author" ? creatorClips[creatorIndex] || null : page === "clip" ? direct : null
    readonly property string selectionId: current ? current.id : ""
    property bool isSaved: !!current && saved.some(function(c) { return c.id === current.id })
    property bool userPaused: false
    property bool quiet: false
    property bool chromeVisible: true
    readonly property string playbackSession: Date.now().toString() + Math.random().toString()
    property double selectedAt: 0
    readonly property string frameKey: selectionId ? Qt.md5(playbackSession + selectionId) : "none"
    property bool filling: false
    readonly property bool showChrome: !viewing || (!swipe.moving &&
        (chromeVisible || userPaused || reactions.busy || !movie.hasFrame || !!failure))
    function showControls() {
        chromeVisible = true
        hideControls.restart()
    }
    readonly property bool needsMore: showingFeed && foreground && !commentsOpen && !provider.loginVisible &&
                                      !!current && !provider.busy && feedState.clips.length - feedState.index <= 6
    function refill() {
        if (!needsMore) return
        if (!provider.errorText) provider.more()
        else if (!retryPagination.running) retryPagination.start()
    }
    Timer { id: retryPagination; interval: 12000; onTriggered: if (app.needsMore) provider.more() }
    Timer {
        id: refillTimer
        interval: 450
        onTriggered: app.refill()
    }
    Timer {
        id: hideControls
        interval: 5000
        onTriggered: if (!app.userPaused && !menu.opened && !scrub.pressed && !app.commentsOpen)
            app.chromeVisible = false
    }
    onUserPausedChanged: showControls()
    onForegroundChanged: if (foreground) refillTimer.restart()
    onCommentsOpenChanged: if (!commentsOpen) { showControls(); refillTimer.restart() }
    property var preparedMedia: ({})
    property var plannedMedia: ({})
    readonly property var selectedMedia: selectionId ? preparedMedia[selectionId] : null
    readonly property string cachedSource: selectedMedia ? selectedMedia.url : ""
    readonly property string activeCodec: selectedMedia ? selectedMedia.codec : ""
    property string mediaError: ""
    property string decoderTried: ""
    property string alertText: ""
    property bool mediaReady: false
    property bool linkPending: false
    property string startupLink: ""
    property string linkReturn: "library"
    property string retryId: ""
    property string triedProfileDetail: ""
    property string linkError: ""
    property string search: ""
    property bool showingFeed: page === "feed"
    readonly property string failure: mediaError || movie.problem || (linkPending ? "" :
        (page === "author" ? creatorError : (!current && showingFeed ? provider.errorText : "")))
    readonly property bool foreground: Qt.application.state === Qt.ApplicationActive
    readonly property bool viewing: (page === "feed" || page === "clip" || page === "author" ||
                                     page === "accountClip") && !provider.loginVisible

    function openProfile(kind) {
        if (!provider.authenticated) { provider.signIn(); return }
        provider.ensureProfile()
        profileAdvancePending = false
        profileDirty = false
        page = "profile"
        profilePanel.open(kind)
    }

    function playProfileClip(i) {
        if (!profilePanel.clips[i]) return
        refreshedProfileClip = null
        profileIndex = i
        page = "accountClip"
        if (profilePanel.clips.length - i <= 2 && profilePanel.hasMore && !profilePanel.busy)
            profilePanel.more()
    }

    function openInbox() {
        inboxReturn = page
        provider.ensureProfile()
        page = "inbox"
    }
    function openComments() {
        if (!current) return
        provider.ensureProfile()
        commentsOpen = true
    }
    function closeComments() {
        Qt.inputMethod.hide()
        commentsOpen = false
    }

    function react(kind) {
        if (!provider.authenticated) { provider.signIn(); return }
        reactions.request(kind)
    }

    function reloadLibrary() {
        try { saved = Library.list() } catch (e) { notify("Не удалось прочитать коллекцию.") }
    }
    function notify(message) { alertText = message; noticeTimer.restart() }
    function toggleSaved() {
        if (!current) return
        try {
            if (isSaved) Library.remove(current.id)
            else Library.add({id: current.id, url: current.url, creator: current.author || ""})
            reloadLibrary()
            notify(isSaved ? "Ролик сохранён" : "Ролик убран")
        } catch (e) { notify("Не удалось изменить коллекцию.") }
    }
    function requestInput(input) {
        retryId = ""
        const profile = /^@([A-Za-z0-9._]{1,32})$|^https:\/\/(?:www\.)?tiktok\.com\/@([A-Za-z0-9._]{1,32})\/?(?:[?#]\S*)?$/i.exec(String(input).trim())
        if (profile) { openCreator(profile[1] || profile[2]); return }
        const parsed = Links.fromText(input)
        if (!parsed) { linkError = "Нужна ссылка на ролик TikTok."; return }
        linkError = ""
        linkReturn = page === "feed" ? "feed" : "library"
        page = "library"
        linkPending = true
        Qt.inputMethod.hide()
        provider.openLink(parsed.url || parsed.shortUrl)
    }
    function openCreator(handle) {
        const version = ++creatorRequest
        if (!creatorReady) { notify("Модуль профилей загружается."); return }
        if (page !== "author") creatorReturn = page
        creatorHandle = handle.replace(/^@/, "")
        creatorIndex = -1; creatorClips = []; creatorError = ""; creatorBusy = true
        page = "author"; Qt.inputMethod.hide()
        media.call("creator.videos", [creatorHandle], function(result) {
            if (version !== creatorRequest) return
            creatorBusy = false
            creatorError = result ? result.error : "Не удалось получить ролики автора."
            creatorClips = result ? result.clips : []
            creatorIndex = creatorClips.length ? 0 : -1
        })
    }
    function receive(transfer) {
        for (let i=0; i<transfer.items.length; ++i) {
            const item = transfer.items[i]
            const text = Links.fromText(item.url) ? String(item.url) : String(item.text)
            if (Links.fromText(text)) { requestInput(text); break }
        }
        transfer.finalize()
    }
    function neighborClip(step) {
        if (page === "feed") return FeedQueue.neighbor(feedState, step, publicReserve)
        if (page === "author") return creatorClips[creatorIndex + step] || null
        if (page === "accountClip") return profilePanel.clips[profileIndex + step] || null
        return null
    }
    function planMedia() {
        if (!mediaReady) return
        const plan = []
        let previous = null
        if (current && !provider.loginVisible) {
            plan.push(current)
            for (let step = 1; step <= 2; ++step) {
                const next = neighborClip(step)
                if (next && !plan.some(function(clip) { return clip.id === next.id })) plan.push(next)
            }
            previous = neighborClip(-1)
        }
        const wanted = {}
        const retained = {}
        for (const clip of previous ? plan.concat([previous]) : plan) {
            const key = (clip.localPublic || "") + "|" + ((clip.qualities || [])[0] || "")
            wanted[clip.id] = key
            if (preparedMedia[clip.id] && plannedMedia[clip.id] === key) retained[clip.id] = preparedMedia[clip.id]
        }
        plannedMedia = wanted
        preparedMedia = retained
        media.call("streamcache.plan", [plan, previous])
    }
    function setPrepared(id, url, codec) {
        const before = preparedMedia[id]
        if (!url && !before) return
        if (before && before.url === url && before.codec === codec) return
        const next = Object.assign({}, preparedMedia)
        if (url) next[id] = {url: url, codec: codec}
        else delete next[id]
        preparedMedia = next
    }
    function resetMedia() {
        mediaError = ""
        userPaused = false
        decoderTried = ""
        planMedia()
    }
    function move(step, target) {
        if (page === "accountClip") {
            if (profilePanel.clips[profileIndex + step]) {
                profileAdvancePending = false
                playProfileClip(profileIndex + step)
            } else if (step > 0 && profilePanel.hasMore) {
                profileAdvancePending = true
                if (!profilePanel.busy) profilePanel.more()
            }
            return
        }
        if (page === "author") {
            if (creatorIndex + step >= 0 && creatorIndex + step < creatorClips.length) creatorIndex += step
            else if (step > 0) notify("Это последний доступный ролик автора.")
            return
        }
        if (page === "clip") {
            const here = saved.findIndex(function(c) { return c.id === current.id })
            if (here >= 0 && saved[here+step]) requestInput(saved[here+step].url)
            return
        }
        if (page !== "feed") return
        const previous = selectionId
        feedState = FeedQueue.move(feedState, step, target, publicReserve)
        if (step > 0) {
            if (previous && previous === selectionId) movie.seek(0)
            refillTimer.restart()
        }
    }
    function receiveBatch(items) {
        feedState = FeedQueue.append(feedState, items)
        planMedia()
    }
    function usePublicReserve() {
        if (page === "feed" && !provider.loginVisible && !feedState.clips.length && publicReserve.length)
            receiveBatch([publicReserve[0]])
    }
    function restartFeed() {
        page = "feed"; feedState = FeedQueue.empty()
        usePublicReserve()
        provider.start()
    }
    function retry() {
        if (!current) { if (page === "author") openCreator(creatorHandle); else restartFeed(); return }
        const id = current.id
        const url = current.url
        retryId = id
        linkPending = true
        mediaError = ""
        setPrepared(id, "", "")
        media.call("streamcache.invalidate", [id], function(ok) {
            if (retryId !== id || !current || current.id !== id) return
            if (ok) provider.openLink(url)
            else {
                retryId = ""; linkPending = false
                mediaError = "Не удалось очистить повреждённый файл видео."
            }
        })
    }
    function back() {
        if (page === "inbox") {
            if (inbox.item) inbox.item.back()
            else page = inboxReturn
            return
        }
        if (commentsOpen) { if (comments.item) comments.item.back(); else closeComments() }
        else if (provider.loginVisible) provider.closeLogin()
        else if (page === "accountClip") {
            profileAdvancePending = false
            page = "profile"
            if (profileDirty) { profileDirty = false; profilePanel.open(profilePanel.kind) }
        }
        else if (page === "profile") { page = "feed"; profilePanel.clear() }
        else if (page === "author") { ++creatorRequest; page = creatorReturn }
        else if (page === "clip") page = linkReturn
        else if (page === "library") { linkPending = false; page = "feed" }
        else menu.close()
    }
    function formatTime(ms) {
        const sec = Math.max(0, Math.floor(ms / 1000))
        return Math.floor(sec / 60) + ":" + ("0" + (sec % 60)).slice(-2)
    }
    function ensureFeed() {
        if (page === "feed" && !feedState.clips.length && !provider.busy && !provider.loginVisible)
            provider.start()
    }
    onPageChanged: {
        if (page === "feed") Qt.callLater(ensureFeed)
    }
    onSelectionIdChanged: {
        selectedAt = Date.now()
        console.info("Loopframe selection", selectionId ? Qt.md5(playbackSession + selectionId) : "none")
        showControls()
        if (commentsOpen) closeComments()
        triedProfileDetail = ""
        if (retryId && (!current || current.id !== retryId)) { retryId = ""; linkPending = false }
        resetMedia()
    }
    Component.onCompleted: {
        reloadLibrary()
        const args = Qt.application.arguments
        for (let i = 1; i < args.length; ++i) {
            if (args[i].indexOf("--loopframe-url=") === 0) {
                const url = args[i].slice("--loopframe-url=".length)
                if (Links.parse(url)) startupLink = url
                break
            }
        }
        provider.start()
    }
    Connections {
        target: ContentHub
        function onImportRequested(transfer) { app.receive(transfer) }
        function onShareRequested(transfer) { app.receive(transfer) }
    }
    Shortcut { sequence: "Escape"; onActivated: app.back() }
    Shortcut { sequence: "Down"; enabled: app.viewing && !app.commentsOpen; onActivated: swipe.advance(1) }
    Shortcut { sequence: "Up"; enabled: app.viewing && !app.commentsOpen; onActivated: swipe.advance(-1) }
    Shortcut { sequence: "Space"; enabled: app.viewing && !app.commentsOpen && !!app.current; onActivated: app.userPaused = !app.userPaused }

    Python {
        id: media
        Component.onCompleted: {
            addImportPath(Qt.resolvedUrl("."))
            setHandler("streamResult", function(id, source, error, codec) {
                if (!app.plannedMedia[id]) return
                app.setPrepared(id, source, codec || "")
                if (!app.current || app.current.id !== id) return
                if (error && app.page === "accountClip" && app.triedProfileDetail !== id && !app.linkPending) {
                    // Profile lists can carry an older CDN link than the post itself.
                    app.triedProfileDetail = id
                    app.retry()
                    return
                }
                app.mediaError = error
            })
            importModule("creator", function() { app.creatorReady = true })
            importModule("streamcache", function() {
                app.mediaReady = true
                app.planMedia()
                media.call("streamcache.recent_public", [], function(rows) {
                    app.publicReserve = rows || []
                    app.usePublicReserve()
                })
            })
        }
        onError: app.mediaError = "Не удалось запустить загрузку видео."
    }
    AccountFeed {
        id: provider
        anchors.fill: parent
        anchors.topMargin: header.height
        z: 5
        visible: loginVisible || pageBatch
        enabled: loginVisible
        readerEnabled: app.foreground && app.showingFeed && !app.commentsOpen
        onLoginResult: function(confirmed, message) {
            app.notify(message)
            if (app.resumeInboxAfterLogin && confirmed) { app.inboxReturn = "feed"; app.page = "inbox" }
            app.resumeInboxAfterLogin = false
        }
        onLoginVisibleChanged: {
            if (loginVisible) {
                app.commentsOpen = false
                reactions.reset()
                app.feedState = FeedQueue.empty(); app.page = "feed"
                profilePanel.clear()
            } else app.usePublicReserve()
            app.planMedia()
        }
        onBusyChanged: if (!busy) refillTimer.restart()
        onSessionChecked: if (app.startupLink) Qt.callLater(function() {
            const url = app.startupLink
            app.startupLink = ""
            if (url && app.page === "feed") app.requestInput(url)
        })
        onBatch: function(clips) { app.receiveBatch(clips) }
        onLinkReady: function(clip) {
            if (!app.linkPending) return
            app.linkPending = false
            app.retryId = ""
            if (app.current && app.current.id === clip.id && app.page !== "library") {
                if (app.page === "clip") app.direct = clip
                else if (app.page === "accountClip") app.refreshedProfileClip = clip
                else if (app.page === "author") {
                    const videos = app.creatorClips.slice()
                    videos[app.creatorIndex] = clip
                    app.creatorClips = videos
                }
                else {
                    const list = app.feedState.clips.map(function(c) { return c.id === clip.id ? clip : c })
                    app.feedState = {clips: list, index: app.feedState.index}
                }
                app.planMedia()
            } else {
                app.direct = clip
                app.page = "clip"
            }
        }
        onErrorTextChanged: {
            if (!errorText) return
            if (app.linkPending) {
                app.linkPending = false
                app.retryId = ""
                if (app.page === "library") app.linkError = errorText
                else app.mediaError = errorText
            }
        }
    }

    VideoReactions {
        id: reactions
        onCommentChecked: function(clipId, row) {
            if (comments.item && comments.item.activeId === clipId) comments.item.updateReaction(row)
        }
        authenticated: provider.authenticated && !provider.loginVisible
        clip: app.current
        onNotice: function(message) { app.notify(message) }
        onFinished: function(clipId, kind, value) {
            if (profilePanel.kind === (kind === "like" ? "likes" : "bookmarks"))
                app.profileDirty = true
        }
    }

    ProfilePanel {
        id: profilePanel
        objectName: "accountVideoLists"
        anchors.fill: parent
        anchors.topMargin: header.height
        visible: app.page === "profile" && !provider.loginVisible
        accountProfile: provider.sessionProfile
        authenticated: provider.authenticated && !provider.loginVisible
        onLoginRequested: provider.signIn()
        onPlayRequested: function(i) { app.playProfileClip(i) }
        onClipsChanged: {
            if (app.page !== "accountClip") return
            if (app.profileAdvancePending && clips[app.profileIndex + 1]) {
                app.profileAdvancePending = false
                app.playProfileClip(app.profileIndex + 1)
            } else app.planMedia()
        }
        onBusyChanged: if (!busy) Qt.callLater(function() {
            if (!profilePanel.busy && !profilePanel.clips[app.profileIndex + 1])
                app.profileAdvancePending = false
        })
    }

    Loader {
        id: comments
        anchors.fill: parent
        z: 7
        active: app.commentsOpen
        sourceComponent: CommentsPanel {
            objectName: "commentsPanel"
            clip: app.current
            accountProfile: provider.sessionProfile
            authenticated: provider.authenticated
            reactionBusy: reactions.busy
            onLikeRequested: function(row) {
                if (!provider.authenticated) { app.closeComments(); provider.signIn(); return }
                reactions.requestComment(row)
            }
            onCloseRequested: app.closeComments()
            onSignInRequested: { app.closeComments(); provider.signIn() }
        }
    }

    Loader {
        id: inbox
        anchors.fill: parent
        anchors.topMargin: header.height
        active: app.page === "inbox" && !provider.loginVisible
        visible: active
        sourceComponent: InboxPanel {
            onSignInRequested: { app.resumeInboxAfterLogin = true; provider.signIn() }
            accountProfile: provider.sessionProfile
            onCloseRequested: { Qt.inputMethod.hide(); app.page = app.inboxReturn }
        }
    }

    Rectangle {
        id: header
        visible: !app.commentsOpen && app.showChrome
        z: 6
        anchors.left: parent.left
        anchors.right: parent.right
        height: units.gu(app.viewing ? 8 : 8.5)
        gradient: Gradient {
            GradientStop { position: 0; color: app.viewing ? "#9c080c0a" : "#172019" }
            GradientStop { position: 1; color: app.viewing ? "transparent" : "#172019" }
        }
        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: units.gu(2)
            anchors.rightMargin: units.gu(1.5)
            spacing: units.gu(1)
            DeckButton {
                visible: app.page !== "feed" || provider.loginVisible
                text: "‹"; Accessible.name: "Назад"
                onClicked: app.back()
            }
            Text {
                Layout.fillWidth: true
                color: "#f4f6ed"
                font.pixelSize: units.gu(2.6)
                font.weight: Font.DemiBold
                elide: Text.ElideRight
                text: provider.loginVisible ? "Вход в TikTok" : app.page === "library" ? "На Redmi" :
                      app.page === "inbox" ? "Сообщения" : app.page === "profile" ? "Мой профиль" : app.page === "accountClip" ? app.profileSection :
                      app.page === "author" ? "@" + app.creatorHandle : app.page === "clip" ? "Ролик" :
                      app.current && app.current.publicRecommendation ? "Общая лента" : provider.authenticated ? "Для вас" : "Лента"
            }
            OverlayButton {
                visible: !provider.loginVisible && app.page === "feed"
                objectName: "openProfileButton"
                text: provider.authenticated ? "Мой профиль" : "Войти в TikTok"
                symbol: "account"
                onClicked: app.openProfile("posts")
            }
            OverlayButton {
                objectName: "openInboxButton"
                visible: !provider.loginVisible && app.page === "feed"
                symbol: "mail-unread"; text: "Сообщения TikTok"
                onClicked: app.openInbox()
            }
            OverlayButton {
                visible: !provider.loginVisible && app.viewing
                text: "Меню аккаунта и ленты"; symbol: "contextual-menu"
                onClicked: menu.open()
            }
        }
    }

    Item {
        id: deck
        anchors.fill: parent
        visible: app.viewing
        enabled: !app.commentsOpen
        clip: true
        Rectangle { anchors.fill: parent; color: "#080c0a" }
        NativePlayer {
            id: movie
            parent: swipe.contentItem
            anchors.fill: parent
            z: -1
            source: app.cachedSource
            active: app.foreground && app.viewing && !menu.opened && !app.commentsOpen
            paused: app.userPaused
            muted: app.quiet || swipe.holding
            synchronizing: swipe.holding
            codec: app.activeCodec
            fillFrame: app.filling
            onProblemChanged: {
                if (!problem || !app.current || !app.cachedSource || app.decoderTried === app.cachedSource) return
                const id = app.selectionId
                const failed = app.cachedSource
                app.decoderTried = failed
                media.call("streamcache.fallback", [id, !movie.hasFrame], function(ok) {
                    if (ok && app.selectionId === id) {
                        if (app.cachedSource === failed) app.setPrepared(id, "", "")
                        app.planMedia()
                    }
                })
            }
            onFirstFrame: function(pixelWidth, pixelHeight) {
                if (app.activeCodec === "hevc" && Date.now() - app.selectedAt < 1400)
                    media.call("streamcache.record_fast_hevc", [])
                console.info("Loopframe frame", app.frameKey, pixelWidth + "x" + pixelHeight)
                if (app.showingFeed && app.current && app.current.publicRecommendation === true && !app.current.localPublic)
                    media.call("streamcache.record_public", [app.selectionId], function(rows) {
                        app.publicReserve = rows || []
                        app.planMedia()
                    })
                app.showControls()
                refillTimer.restart()
            }
        }
        ScreenSaver { screenSaverEnabled: !(app.viewing && app.foreground && movie.playing && movie.hasFrame) }
        SwipeDeck {
            id: swipe
            anchors.fill: parent
            enabled: app.viewing && !app.commentsOpen && (!!app.current || app.showingFeed)
            currentClip: app.current
            previousClip: app.neighborClip(-1)
            nextClip: app.neighborClip(1)
            hasFrame: movie.hasFrame
            playbackPosition: movie.position
            playbackDuration: movie.duration
            playbackSeekable: movie.seekable
            paused: app.userPaused
            previewsActive: app.foreground && app.viewing && !app.commentsOpen && !menu.opened
            preparedMedia: app.preparedMedia
            previewQml: Qt.resolvedUrl("MotionLayer.qml")
            crop: app.filling
            threshold: units.gu(5)
            onStepRequested: function(step, target) { app.move(step, target) }
            onPreviewPresented: function(frame, position) {
                console.info("Loopframe preview", app.frameKey, frame, position)
            }
            onCatchUpRequested: function(position) { movie.seek(position) }
            onTapped: if ((movie.hasFrame || currentPreviewReady) && !app.failure) app.userPaused = !app.userPaused
        }
        ColumnLayout {
            id: loadingState
            parent: app.failure ? deck : swipe.contentItem
            anchors.centerIn: parent
            width: parent.width - units.gu(6)
            readonly property bool waiting: app.viewing && !app.current && !app.failure
            property bool indicate: false
            onWaitingChanged: if (!waiting) indicate = false
            visible: app.failure ? !swipe.moving : indicate
            Timer {
                interval: 800
                running: loadingState.waiting
                onTriggered: loadingState.indicate = true
            }
            spacing: units.gu(1.5)
            BusyIndicator {
                Layout.alignment: Qt.AlignHCenter
                visible: running
                running: parent.visible && !app.failure
                palette.dark: "#c5e8a4"
            }
            Text {
                Layout.fillWidth: true
                color: "#eaf3e7"
                wrapMode: Text.Wrap
                horizontalAlignment: Text.AlignHCenter
                text: app.failure || "Загрузка ленты…"
                font.pixelSize: units.gu(2.1)
            }
            DeckButton {
                Layout.alignment: Qt.AlignHCenter
                visible: !!app.failure; highlightedAction: true
                text: "Повторить"
                onClicked: app.retry()
            }
        }
    }

    Rectangle {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: panel.implicitHeight + units.gu(5)
        visible: app.viewing && !app.commentsOpen && !!app.current && app.showChrome
        gradient: Gradient {
            GradientStop { position: 0; color: "transparent" }
            GradientStop { position: 1; color: "#ca080c0a" }
        }
        ColumnLayout {
            id: panel
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.margins: units.gu(1.5)
            spacing: units.gu(0.35)
            RowLayout {
                Layout.fillWidth: true
                Text {
                    Layout.fillWidth: true; color: "white"; font.weight: Font.DemiBold
                    font.pixelSize: units.gu(2.35); elide: Text.ElideRight; textFormat: Text.PlainText
                    text: app.current ? app.current.author : ""
                }
                Text {
                    color: "#f0f3eb"; font.pixelSize: units.gu(1.65)
                    text: reactions.busy ? "Сохранение…" : app.formatTime(movie.position) + " / " + app.formatTime(movie.duration)
                }
            }
            Text {
                Layout.fillWidth: true; visible: !!text; color: "white"
                font.pixelSize: units.gu(1.85); wrapMode: Text.Wrap
                maximumLineCount: 2; elide: Text.ElideRight; textFormat: Text.PlainText
                text: app.current ? app.current.description || "" : ""
            }
            Slider {
                id: scrub
                Layout.fillWidth: true
                Layout.preferredHeight: units.gu(3.4)
                enabled: movie.seekable && movie.duration > 0
                Accessible.name: "Позиция видео"
                from: 0; to: Math.max(1,movie.duration)
                property real requestedTime: -1
                live: false
                Connections {
                    target: movie
                    function onPositionChanged() { if (!scrub.pressed) scrub.value = movie.position }
                }
                onMoved: {
                    if (pressed) requestedTime = position * to
                    else movie.seek(position * to)
                }
                onPressedChanged: {
                    app.showControls()
                    if (!pressed && requestedTime >= 0) {
                        movie.seek(requestedTime)
                        requestedTime = -1
                    }
                }
                background: Rectangle {
                    x: scrub.leftPadding; y: scrub.topPadding + (scrub.availableHeight-height)/2
                    width: scrub.availableWidth; height: units.gu(0.5); radius: height/2
                    color: "#455648"
                    Rectangle { width: scrub.visualPosition*parent.width; height: parent.height; radius: height/2; color: "#d1eca0" }
                }
                handle: Rectangle {
                    width: units.gu(1.55); height: width; radius: width/2; color: "#d1eca0"
                    x: scrub.leftPadding + scrub.visualPosition * (scrub.availableWidth-width)
                    y: scrub.topPadding + (scrub.availableHeight-height)/2
                }
            }
        }
    }
    Column {
        visible: app.viewing && !app.commentsOpen && !!app.current && app.showChrome
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.rightMargin: units.gu(1.2)
        anchors.bottomMargin: panel.implicitHeight + units.gu(4)
        spacing: units.gu(0.85)
        OverlayButton {
            objectName: "likeButton"
            symbol: "like"
            selected: reactions.liked === true
            text: selected ? "Снять лайк" : "Поставить лайк"
            enabled: !reactions.busy
            onClicked: { app.showControls(); app.react("like") }
        }
        OverlayButton {
            objectName: "commentsButton"
            symbol: "message"; text: "Комментарии"
            onClicked: app.openComments()
        }
        OverlayButton {
            objectName: "bookmarkButton"
            symbol: "bookmark"; selected: reactions.bookmarked === true
            text: selected ? "Убрать из закладок TikTok" : "Добавить в закладки TikTok"
            enabled: !reactions.busy
            onClicked: { app.showControls(); app.react("bookmark") }
        }
    }
    OverlayButton {
        anchors.centerIn: parent
        visible: app.viewing && !app.commentsOpen && app.userPaused && (movie.hasFrame || swipe.currentPreviewReady)
        text: "Продолжить воспроизведение"; symbol: "media-playback-start"
        onClicked: app.userPaused = false
    }

    ColumnLayout {
        visible: app.page === "library" && !provider.loginVisible
        anchors.fill: parent
        anchors.topMargin: header.height + units.gu(2)
        anchors.leftMargin: units.gu(2); anchors.rightMargin: units.gu(2)
        anchors.bottomMargin: units.gu(2)
        spacing: units.gu(1.5)
        TextField {
            id: entry
            Layout.fillWidth: true; Layout.preferredHeight: units.gu(6)
            font.pixelSize: units.gu(2)
            placeholderText: "Ссылка на ролик или @автор"
            Accessible.name: placeholderText
            inputMethodHints: Qt.ImhUrlCharactersOnly | Qt.ImhNoPredictiveText
            onAccepted: app.requestInput(text)
        }
        RowLayout {
            Layout.fillWidth: true
            DeckButton {
                text: "Вставить"; Layout.fillWidth: true
                onClicked: { entry.clear(); entry.paste(); if (entry.text) app.requestInput(entry.text) }
            }
            DeckButton {
                text: app.linkPending ? "Загрузка…" : "Открыть"; Layout.fillWidth: true; highlightedAction: true
                enabled: !app.linkPending && !!entry.text.trim()
                onClicked: app.requestInput(entry.text)
            }
        }
        Text {
            visible: !!app.linkError; text: app.linkError; color: "#efbe9e"
            Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: units.gu(1.9)
        }
        TextField {
            visible: app.saved.length > 1
            Layout.fillWidth: true; Layout.preferredHeight: units.gu(6)
            placeholderText: "Поиск по автору или ID"
            font.pixelSize: units.gu(2)
            onTextChanged: app.search = text.trim().toLowerCase()
        }
        Text {
            text: app.saved.length ? "Сохранённые · " + app.saved.length : "Здесь появятся сохранённые ролики."
            color: "#cddbc9"; wrapMode: Text.Wrap; Layout.fillWidth: true; font.pixelSize: units.gu(2)
        }
        ListView {
            Layout.fillWidth: true; Layout.fillHeight: true; spacing: units.gu(1); clip: true
            model: app.saved.filter(function(c){return !app.search || (c.creator+" "+c.id).toLowerCase().indexOf(app.search)>=0})
            delegate: DeckButton {
                width: ListView.view.width; text: modelData.creator || modelData.id
                onClicked: app.requestInput(modelData.url)
            }
        }
    }

    Popup {
        id: menu
        parent: Overlay.overlay
        x: parent ? (parent.width-width)/2 : 0
        y: parent ? parent.height-height-units.gu(2) : 0
        width: parent ? Math.min(parent.width-units.gu(4),units.gu(48)) : 0
        padding: units.gu(2)
        modal: true; focus: true
        onClosed: app.showControls()
        background: Rectangle { radius: units.gu(2); color: "#253128"; border.color: "#3d5140" }
        contentItem: ColumnLayout {
            spacing: units.gu(1)
            Text {
                Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: units.gu(2.1)
                color: "#f2f5e9"
                text: provider.authenticated ? "Вход в TikTok выполнен" : provider.accountIssue || "Гостевая лента"
            }
            DeckButton {
                text: provider.authenticated ? "Аккаунт TikTok" : "Войти в TikTok"
                highlightedAction: true; Layout.fillWidth: true
                onClicked: { menu.close(); provider.signIn() }
            }
            DeckButton {
                text: "Мой профиль"; visible: provider.authenticated; Layout.fillWidth: true
                onClicked: { menu.close(); app.openProfile("posts") }
            }
            DeckButton {
                text: "Коллекция на Redmi"; Layout.fillWidth: true
                onClicked: { menu.close(); app.page = "library" }
            }
            DeckButton {
                text: app.isSaved ? "Убрать с Redmi" : "Сохранить на Redmi"
                visible: !!app.current; Layout.fillWidth: true
                onClicked: { menu.close(); app.toggleSaved() }
            }
            DeckButton {
                text: "Ещё от автора"; visible: !!app.current && app.page !== "author"
                Layout.fillWidth: true
                onClicked: { menu.close(); app.openCreator(app.current.author) }
            }
            DeckButton {
                visible: app.viewing && !!app.current; Layout.fillWidth: true
                text: (app.filling ? "Показать кадр целиком" : "Заполнить экран") +
                      (movie.frameSize.width > 0 ? " · " + movie.frameSize.width + "×" + movie.frameSize.height : "")
                onClicked: { app.filling = !app.filling; menu.close() }
            }
            DeckButton {
                text: "Обновить ленту"; Layout.fillWidth: true
                onClicked: { menu.close(); app.restartFeed() }
            }
            DeckButton {
                text: app.quiet ? "Включить звук" : "Выключить звук"; Layout.fillWidth: true
                onClicked: { menu.close(); app.quiet = !app.quiet }
            }
            DeckButton {
                text: "Копировать ссылку"; visible: !!app.current; Layout.fillWidth: true
                onClicked: { copyBuffer.text = app.current.url; copyBuffer.selectAll(); copyBuffer.copy(); copyBuffer.clear(); menu.close(); app.notify("Ссылка скопирована") }
            }
            DeckButton { text: "Закрыть"; Layout.fillWidth: true; onClicked: menu.close() }
        }
    }
    TextEdit { id: copyBuffer; visible: false; textFormat: TextEdit.PlainText }
    Rectangle {
        anchors.horizontalCenter: parent.horizontalCenter
        y: header.height + units.gu(1)
        z: 8; color: "#ef26352b"; radius: units.gu(1.5)
        width: Math.min(parent.width-units.gu(4),toast.implicitWidth+units.gu(3))
        height: toast.implicitHeight+units.gu(2)
        visible: !!app.alertText && !provider.loginVisible
        Text {
            id: toast; anchors.centerIn: parent; width: parent.width-units.gu(3)
            text: app.alertText; textFormat: Text.PlainText; wrapMode: Text.Wrap
            font.pixelSize: units.gu(1.9); color: "#f0f7e9"
        }
    }
    Timer { id: noticeTimer; interval: 3800; onTriggered: app.alertText = "" }
}
