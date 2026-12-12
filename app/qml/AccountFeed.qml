import QtQuick 2.15
import io.thp.pyotherside 1.5

Item {
    id: provider
    property bool busy: false
    property bool loginVisible: false
    property bool authenticated: false
    property string accountIssue: ""
    property string errorText: ""
    signal batch(var clips)
    signal linkReady(var clip)
    signal sessionChecked()
    signal loginResult(bool confirmed, string message)
    property bool persistencePending: false
    property bool profileNeeded: false
    readonly property var sessionProfile: persistentProfile.item
    property bool readerEnabled: true

    function ensureProfile() { profileNeeded = true }
    onReaderEnabledChanged: {
        if (!readerEnabled && pageBatch) {
            // Keep the site's continuation while the viewer reads comments.
            // Other operations, such as opening a shared link, can run normally.
            pageBatch = false
            pausedRequest = true
            busy = false
        } else if (readerEnabled && pausedRequest && !loginVisible) {
            beginReader()
        }
    }

    property bool pythonReady: false
    property int generation: 0
    property var pending: null
    property bool readerSession: false
    property bool pageBatch: false
    property bool pausedRequest: false
    property int readerCount: 0
    property int sessionCount: 0
    property bool receivedFirstBatch: false
    property bool triedPublicBatch: false
    property bool publicPending: false
    onReaderSessionChanged: if (!readerSession) sessionCount = 0

    function deliver(clips) {
        if (!clips.length) return
        receivedFirstBatch = true
        batch(clips)
    }

    function requestPublicStarter() {
        if (receivedFirstBatch || triedPublicBatch || !authenticated) return
        triedPublicBatch = true
        publicPending = true
        const version = generation
        backend.call("tiktokfeed.public_start", [], function(clips) {
            if (version !== generation) return
            publicPending = false
            if (clips && !receivedFirstBatch) deliver(clips)
            if (!pageBatch && !pausedRequest) {
                if (!receivedFirstBatch)
                    errorText = qsTr("TikTok пока не прислал ролики. Попробуйте обновить ленту.")
                busy = false
            }
        })
    }

    Timer {
        interval: 5000
        running: provider.pageBatch && provider.authenticated &&
                 !provider.receivedFirstBatch && !provider.triedPublicBatch
        onTriggered: provider.requestPublicStarter()
    }

    Timer {
        interval: 120000
        running: provider.readerSession && !provider.pageBatch
        onTriggered: provider.readerSession = false
    }

    function beginReader() {
        pausedRequest = !readerEnabled
        if (!readerEnabled) { busy = false; return }
        readerCount = 0
        errorText = ""
        busy = true
        pageBatch = true
        readerSession = true
        profileNeeded = true
        if (persistentProfile.status === Loader.Error || page.status === Loader.Error) pageUnavailable()
    }

    function finishReader(failed) {
        if (!pageBatch) return
        if (failed && !readerCount) requestPublicStarter()
        pageBatch = false
        // Long pages retain old articles in Chromium. A later request can
        // open a fresh page once the existing one has supplied a long queue.
        if (failed || sessionCount >= 96) readerSession = false
        if (failed && !readerCount && !publicPending) {
            errorText = qsTr("TikTok пока не прислал следующую подборку.")
        }
        busy = publicPending
    }

    function pageUnavailable() {
        if (pageBatch) {
            finishReader(true)
        } else if (loginVisible) {
            loginVisible = false
            busy = false
            errorText = qsTr("Не удалось открыть страницу TikTok.")
        }
    }

    function submit(name, args) {
        const version = ++generation
        busy = true
        errorText = ""
        if (!pythonReady) {
            pending = {name: name, args: args}
            return
        }
        backend.call("tiktokfeed." + name, args, function(result) {
            if (version !== generation) return
            if (!result) {
                busy = false
                errorText = qsTr("Не удалось прочитать ответ TikTok.")
                return
            }
            if (name === "open_link") {
                busy = false
                errorText = result.error || ""
                if (result.clip) linkReady(result.clip)
                return
            }
            authenticated = result.authenticated === true
            accountIssue = result.accountIssue || ""
            if (name === "start") sessionChecked()
            if ((name === "start" || name === "more") && result.empty) {
                beginReader()
                return
            }
            busy = false
            errorText = result.error || ""
            deliver(result.clips)
        })
    }

    function start() {
        receivedFirstBatch = false
        triedPublicBatch = false
        publicPending = false
        readerSession = false
        pausedRequest = false
        pageBatch = false
        submit("start", [])
    }
    function more() {
        if (busy || loginVisible || !readerEnabled) return
        if (readerSession) beginReader()
        else submit("more", [])
    }
    function openLink(url) {
        publicPending = false
        pausedRequest = false
        pageBatch = false
        submit("open_link", [String(url)])
    }
    function signIn() {
        ++generation
        publicPending = false
        pausedRequest = false
        readerSession = false
        pageBatch = false
        busy = false
        errorText = ""
        profileNeeded = true
        persistencePending = false
        loginVisible = true
        if (persistentProfile.status === Loader.Error || page.status === Loader.Error) {
            pageUnavailable()
            return
        }
        if (page.item && !page.item.signingIn)
            page.item.begin(true)
    }
    function closeLogin() {
        if (loginVisible && page.item) page.item.confirmExit()
    }
    function finishLogin(confirmed) {
        if (!loginVisible) return
        ++generation
        loginVisible = false
        persistencePending = false
        loginResult(confirmed, confirmed ? qsTr("Вход в TikTok подтверждён.") : qsTr("Вход не подтверждён."))
        loginFinished.restart()
    }
    function verifyPersistence() {
        if (persistencePending || !loginVisible) return
        const version = generation
        persistencePending = true
        backend.call("tiktokfeed.verify_persisted", [], function(ok) {
            if (version !== generation || !loginVisible) return
            persistencePending = false
            if (ok === true) finishLogin(true)
        })
    }
    Timer {
        id: loginFinished
        // Resume native media after the login view has left the scene.
        interval: 600
        onTriggered: provider.start()
    }
    Python {
        id: backend
        Component.onCompleted: {
            addImportPath(Qt.resolvedUrl("."))
            importModule("tiktokfeed", function() {
                provider.pythonReady = true
                if (provider.pending) {
                    const op = provider.pending
                    provider.pending = null
                    provider.submit(op.name, op.args)
                }
            })
        }
        onError: {
            provider.busy = false
            provider.errorText = qsTr("Не удалось запустить загрузку данных TikTok.")
        }
    }
    // Keep the login profile independent of the metadata page's lifetime.
    Loader {
        id: persistentProfile
        active: provider.profileNeeded
        source: "SessionProfile.qml"
        onStatusChanged: if (status === Loader.Error) provider.pageUnavailable()
    }
    Loader {
        id: page
        anchors.fill: parent
        active: (provider.loginVisible || provider.readerSession) && persistentProfile.status === Loader.Ready
        sourceComponent: Component {
            AccountPage {
                accountProfile: persistentProfile.item
                needsIdentity: provider.authenticated
                collecting: provider.pageBatch && provider.readerEnabled
            }
        }
        onLoaded: item.begin(provider.loginVisible)
        onStatusChanged: if (status === Loader.Error) provider.pageUnavailable()
    }
    Connections {
        target: page.item
        function onCancelRequested() { provider.finishLogin(false) }
        function onPersistenceRequested() { provider.verifyPersistence() }
        function onRowsReceived(rows) {
            if (!provider.readerSession) return
            const version = provider.generation
            backend.call("tiktokfeed.page_batch", [rows], function(result) {
                if (version !== provider.generation || !provider.readerSession) return
                if (result && result.clips.length) {
                    provider.sessionCount += result.clips.length
                    provider.readerCount += result.clips.length
                    provider.deliver(result.clips)
                    if (provider.readerCount >= 8) provider.finishReader(false)
                }
            })
        }
        function onBatchFailed() {
            if (!provider.pageBatch) return
            provider.finishReader(true)
        }
    }
}
