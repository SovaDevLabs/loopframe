import QtQuick 2.15
import QtWebEngine 1.10

WebEngineView {
    id: view
    property var accountProfile
    property string clipId
    property string clipUrl
    property string draft
    property bool submitting: false
    property bool ready: false
    property bool sent: false
    property bool ended: false
    property double began: Date.now()
    property bool probing: false
    signal completed(var row)
    signal failed(string message)
    profile: accountProfile
    opacity: 0
    enabled: false
    audioMuted: true
    settings.autoLoadImages: false
    settings.playbackRequiresUserGesture: true
    settings.javascriptCanAccessClipboard: false
    settings.localContentCanAccessFileUrls: false
    settings.localContentCanAccessRemoteUrls: false
    settings.unknownUrlSchemePolicy: WebEngineSettings.DisallowUnknownUrlSchemes
    url: clipUrl
    userScripts: [
        WebEngineScript {
            name: "Loopframe comment editor"
            injectionPoint: WebEngineScript.DocumentCreation
            worldId: WebEngineScript.MainWorld
            sourceUrl: Qt.resolvedUrl("CommentAction.js")
        }
    ]
    function stopWith(message) {
        if (ended) return
        ended = true
        failed(message)
    }
    function start(text) {
        if (submitting || ended || !text.trim()) return
        draft = text
        began = Date.now()
        submitting = true
    }
    function uncertain() { return "Ответ TikTok не получен. Обновите список перед повторной отправкой." }
    onNavigationRequested: function(request) {
        if (!request.isMainFrame) return
        const safe = /^https:\/\/www\.tiktok\.com\/@[\w.-]+\/video\/(\d{10,22})\/?(?:[?#].*)?$/.exec(String(request.url))
        if (String(request.url) !== "about:blank" && (!safe || safe[1] !== clipId))
            request.action = WebEngineNavigationRequest.IgnoreRequest
    }
    onNewViewRequested: function(request) {}
    onJavaScriptConsoleMessage: function(level,message,lineNumber,sourceId) {}
    onRenderProcessTerminated: stopWith(sent ? uncertain() : "Не удалось открыть форму комментария.")
    onLoadingChanged: function(request) {
        if (request.status === WebEngineView.LoadFailedStatus)
            stopWith(sent ? uncertain() : "Не удалось загрузить форму TikTok.")
    }
    Timer {
        interval: 450; running: !view.ended && (!view.ready || view.submitting); repeat: true
        onTriggered: {
            if (Date.now() - view.began > 30000) {
                view.stopWith(view.sent ? view.uncertain() : "TikTok не открыл форму отправки для этого ролика.")
                return
            }
            if (view.probing) return
            view.probing = true
            const args = [view.clipId, view.draft, view.submitting].map(function(part) { return JSON.stringify(part) }).join(",")
            view.runJavaScript("window.loopframeCommentStep && window.loopframeCommentStep(" + args + ")", function(result) {
                view.probing = false
                if (!result || view.ended) return
                if (result.state === "ready") view.ready = true
                else if (result.state === "sent") view.sent = true
                else if (result.state === "published") { view.ended = true; view.completed(result.row) }
                else if (result.state === "wrong") view.stopWith("Ролик на странице TikTok изменился.")
                else if (result.state === "unconfirmed") view.stopWith(view.uncertain())
                else if (result.state === "session") view.stopWith("TikTok не подтвердил вход. Войдите в аккаунт снова.")
                else if (result.state === "empty") view.stopWith("Введите текст комментария.")
                else if (result.state === "rejected") view.stopWith("TikTok отклонил публикацию комментария" + (result.code ? " (код " + result.code + ")" : "") + ".")
            })
        }
    }
}
