import QtQuick 2.15
import QtWebEngine 1.10

WebEngineView {
    id: page
    property var op
    property string phase: "idle"
    property bool awaiting: false
    signal result(bool ok, string message, var confirmedValue)

    audioMuted: true
    settings.autoLoadImages: false
    settings.playbackRequiresUserGesture: true
    settings.javascriptCanAccessClipboard: false
    settings.localContentCanAccessFileUrls: false
    settings.localContentCanAccessRemoteUrls: false
    settings.unknownUrlSchemePolicy: WebEngineSettings.DisallowUnknownUrlSchemes
    zoomFactor: 1
    userScripts: [
        WebEngineScript {
            name: "Loopframe reaction receipts"
            injectionPoint: WebEngineScript.DocumentCreation
            worldId: WebEngineScript.MainWorld
            sourceUrl: Qt.resolvedUrl("ReactionBridge.js")
        },
        WebEngineScript {
            name: "Loopframe account verification"
            injectionPoint: WebEngineScript.DocumentReady
            worldId: WebEngineScript.ApplicationWorld
            sourceUrl: Qt.resolvedUrl("AccountCheck.js")
        }
    ]

    function begin() {
        if (!profile || !op) return
        phase = "identity"
        url = op.url + "?lang=en"
    }
    function finish(ok,message,confirmedValue) {
        if (phase === "finished" || phase === "idle") return
        phase = "finished"
        result(ok,message,typeof confirmedValue === "boolean" ? confirmedValue : null)
    }
    function tick() {
        if (awaiting || !op || phase === "finished" || phase === "idle") return
        const stage = phase
        awaiting = true
        if (phase === "identity") {
            runJavaScript("window.loopframeAccountState && window.loopframeAccountState()",
                          WebEngineScript.ApplicationWorld, function(state) {
                awaiting = false
                if (stage !== phase) return
                if (state === "confirmed") phase = "apply"
                else if (state === "guest") finish(false,"Войдите в аккаунт TikTok ещё раз.")
            })
            return
        }
        const expression = phase === "apply"
            ? "start(" + [JSON.stringify(op.id), JSON.stringify(op.kind), op.desired ? "true" : "false"].join(",") + ")"
            : "poll()"
        runJavaScript("window.loopframeReactions && window.loopframeReactions." + expression,
                      WebEngineScript.MainWorld, function(reply) {
            awaiting = false
            if (!reply || stage !== phase) return
            if (reply.phase === "done") {
                const message = op.kind === "like" ? (op.desired ? "Вам нравится этот ролик." : "Лайк снят.")
                                                    : (op.desired ? "Ролик в закладках TikTok." : "Закладка удалена.")
                finish(true,message)
            } else if (reply.phase === "sent") phase = "receipt"
            else if (reply.phase === "reverted" || reply.phase === "unchanged")
                finish(false,op.kind === "like" ? "TikTok не сохранил изменение лайка. Проверьте раздел «Понравившиеся»." :
                                                "TikTok не сохранил изменение закладки. Проверьте раздел «Закладки».", !op.desired)
            else if (reply.phase === "rejected") finish(false,"TikTok отклонил изменение.",!op.desired)
            else if (reply.phase === "invalid" || reply.phase === "disabled")
                finish(false,"Действие недоступно для этого ролика.")
        })
    }

    onNavigationRequested: function(request) {
        if (!request.isMainFrame || !op) return
        const destination = String(request.url).split(/[?#]/)[0].replace(/\/$/,"")
        if (destination !== op.url.replace(/\/$/,"") && destination !== "about:blank") {
            request.action = WebEngineNavigationRequest.IgnoreRequest
            finish(false,"TikTok изменил страницу. Откройте ролик заново.")
        }
    }
    onLoadingChanged: function(request) {
        if (request.status === WebEngineView.LoadFailedStatus)
            finish(false,"Не удалось загрузить страницу ролика.")
    }
    onRenderProcessTerminated: finish(false,"Не удалось получить подтверждение TikTok.")
    onJavaScriptConsoleMessage: function(level,message,lineNumber,sourceId) {}
    Timer { interval: 500; repeat: true; running: page.phase !== "idle" && page.phase !== "finished"; onTriggered: page.tick() }
}
