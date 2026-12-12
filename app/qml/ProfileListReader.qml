import QtQuick 2.15
import QtWebEngine 1.10

WebEngineView {
    id: reader
    property string handle
    property string kind
    property bool reading: false
    property bool advance: false
    property bool sampling: false
    signal pageFound(var data)
    signal failed(string message)
    url: "https://www.tiktok.com/@" + handle
    opacity: 0
    enabled: false
    audioMuted: true
    settings.autoLoadImages: false
    settings.playbackRequiresUserGesture: true
    settings.javascriptCanAccessClipboard: false
    settings.localContentCanAccessFileUrls: false
    settings.localContentCanAccessRemoteUrls: false
    settings.unknownUrlSchemePolicy: WebEngineSettings.DisallowUnknownUrlSchemes
    userScripts: [
        WebEngineScript {
            name: "Loopframe profile metadata"
            injectionPoint: WebEngineScript.DocumentCreation
            worldId: WebEngineScript.MainWorld
            sourceUrl: Qt.resolvedUrl("ProfileListPage.js")
        }
    ]
    onNavigationRequested: function(request) {
        const path = String(request.url).split(/[?#]/)[0].replace(/\/$/, "")
        if (request.isMainFrame && path !== "https://www.tiktok.com/@" + handle && path !== "about:blank")
            request.action = WebEngineNavigationRequest.IgnoreRequest
    }
    onLoadingChanged: function(result) {
        if (result.status === WebEngineView.LoadFailedStatus)
            failed("Не удалось загрузить список TikTok.")
    }
    onRenderProcessTerminated: failed("TikTok прервал загрузку списка.")
    onJavaScriptConsoleMessage: function(level, message, lineNumber, sourceId) {}
    Timer {
        interval: 550
        running: reader.reading
        repeat: true
        onTriggered: {
            if (reader.sampling) return
            reader.sampling = true
            reader.runJavaScript("window.loopframeProfilePage && window.loopframeProfilePage(" +
                                 JSON.stringify(reader.kind) + "," + JSON.stringify(reader.handle) +
                                 "," + reader.advance + ")", function(data) {
                reader.sampling = false
                if (data && reader.reading) reader.pageFound(data)
            })
        }
    }
}
