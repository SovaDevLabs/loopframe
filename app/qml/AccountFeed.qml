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
    onReaderSessionChanged: if (!readerSession) sessionCount = 0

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
        profileNeeded = true
        pageBatch = true
        readerSession = true
    }

    function finishReader(failed) {
        if (!pageBatch) return
        pageBatch = false
        // Long pages retain old articles in Chromium. A later request can
        // open a fresh page once the existing one has supplied a long queue.
        if (failed || sessionCount >= 96) readerSession = false
        if (failed && !readerCount) {
            errorText = qsTr("TikTok пока не прислал следующую подборку.")
        }
        busy = false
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
            if ((name === "start" || name === "more") && result.empty) {
                beginReader()
                return
            }
            busy = false
            errorText = result.error || ""
            if (result.clips.length) batch(result.clips)
        })
    }

    function start() {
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
        pausedRequest = false
        pageBatch = false
        submit("open_link", [String(url)])
    }
    function signIn() {
        ++generation
        pausedRequest = false
        readerSession = false
        pageBatch = false
        busy = false
        errorText = ""
        profileNeeded = true
        persistencePending = false
        loginVisible = true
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
        onStatusChanged: {
            if (status === Loader.Error) {
                provider.busy = false
                provider.loginVisible = false
                provider.pageBatch = false
                provider.readerSession = false
                provider.errorText = qsTr("Не удалось открыть страницу TikTok.")
            }
        }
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
                    provider.batch(result.clips)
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
