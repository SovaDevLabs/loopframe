import QtQuick 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15
import QtWebEngine 1.10
import Lomiri.Components 1.3 as Lomiri

Rectangle {
    id: page
    property var accountProfile
    property var op
    readonly property string title: !op ? "" : op.kind === "like" ? "Лайк ролика" :
                                     op.kind === "bookmark" ? "Закладка" : "Лайк комментария"
    readonly property string target: op ? op.url + (op.row ? "?cid=" +
                                     encodeURIComponent(Qt.btoa(String(op.row.id)).replace(/=+$/, "")) : "") : ""
    property bool checking: false
    property string checkMessage: ""
    property bool failed: false
    property int attempts: 0
    signal closeRequested(bool report)
    color: "#172019"

    function allowed(url) {
        const value = String(url)
        const path = value.split(/[?#]/)[0].replace(/\/$/, "")
        return !!op && (path === op.url.replace(/\/$/, "") || value === "about:blank" ||
                        /^https:\/\/www\.tiktok\.com\/login(?:[/?#]|$)/.test(value))
    }
    // Consume touches on the native toolbar and loading/error background.
    MouseArea { anchors.fill: parent }
    ColumnLayout {
        anchors.fill: parent
        spacing: 0
        RowLayout {
            Layout.fillWidth: true
            Layout.margins: units.gu(1)
            DeckButton {
                text: "‹"; Accessible.name: "Вернуться"; onClicked: page.closeRequested(false)
            }
            Text {
                Layout.fillWidth: true
                color: "white"; text: page.title; textFormat: Text.PlainText
                elide: Text.ElideRight; font.pixelSize: units.gu(2.2); font.weight: Font.DemiBold
            }
            DeckButton {
                text: page.checking ? "Проверка…" : "Проверить"; compact: true; enabled: !page.checking
                Accessible.name: "Вернуться и проверить реакцию в TikTok"
                onClicked: page.closeRequested(true)
            }
        }
        Text {
            Layout.fillWidth: true
            Layout.leftMargin: units.gu(1.5); Layout.rightMargin: units.gu(1.5); Layout.bottomMargin: units.gu(1)
            color: "#dfebd8"; font.pixelSize: units.gu(1.8); textFormat: Text.PlainText
            wrapMode: Text.Wrap; maximumLineCount: 3; elide: Text.ElideRight
            text: page.checkMessage || (!page.op ? "" : page.op.kind === "comment" ?
                "Нажмите сердце рядом с комментарием " + page.op.row.author + " «" + page.op.row.text + "»." :
                page.op.kind === "bookmark" ? "Нажмите значок закладки на странице TikTok." :
                                              "Нажмите сердце на странице TikTok.")
        }
        ProgressBar {
            Layout.fillWidth: true
            visible: web.loading
            from: 0; to: 100; value: web.loadProgress
        }
        WebEngineView {
            id: web
            Layout.fillWidth: true; Layout.fillHeight: true
            visible: !page.failed
            profile: page.accountProfile
            url: page.target
            audioMuted: true
            zoomFactor: Math.max(0.5, Math.min(1.4, width / 820))
            settings.playbackRequiresUserGesture: true
            settings.javascriptCanAccessClipboard: false
            settings.localContentCanAccessFileUrls: false
            settings.localContentCanAccessRemoteUrls: false
            settings.unknownUrlSchemePolicy: WebEngineSettings.DisallowUnknownUrlSchemes
            userScripts: [
                WebEngineScript {
                    name: "Loopframe reaction guide"
                    injectionPoint: WebEngineScript.DocumentReady
                    worldId: WebEngineScript.ApplicationWorld
                    sourceUrl: Qt.resolvedUrl("ReactionBridge.js")
                }
            ]
            onNavigationRequested: function(request) {
                if (request.isMainFrame && !page.allowed(request.url))
                    request.action = WebEngineNavigationRequest.IgnoreRequest
            }
            onNewViewRequested: function(request) {
                if (request.userInitiated && page.allowed(request.requestedUrl)) web.url = request.requestedUrl
            }
            onJavaScriptConsoleMessage: function(level,message,lineNumber,sourceId) {}
            onLoadingChanged: function(request) {
                if (request.status === WebEngineView.LoadStartedStatus) {
                    page.failed = false; page.attempts = 0
                } else if (request.status === WebEngineView.LoadFailedStatus) page.failed = true
            }
            onRenderProcessTerminated: page.failed = true
        }
        ColumnLayout {
            Layout.fillWidth: true; Layout.fillHeight: true
            visible: page.failed
            Item { Layout.fillHeight: true }
            Text {
                Layout.alignment: Qt.AlignHCenter; color: "white"; text: "TikTok не открыл страницу."
                font.pixelSize: units.gu(2)
            }
            DeckButton { Layout.alignment: Qt.AlignHCenter; text: "Повторить"; onClicked: web.reload() }
            Item { Layout.fillHeight: true }
        }
        DeckButton {
            Layout.alignment: Qt.AlignHCenter; Layout.margins: units.gu(.6)
            text: "Открыть в системном браузере"; compact: true
            onClicked: if (page.target) Qt.openUrlExternally(page.target)
        }
    }
    Timer {
        interval: 600; repeat: true
        running: !!page.op && !page.failed && !web.loading && page.attempts < 16
        onTriggered: {
            ++page.attempts
            const row = page.op.row
            const args = [page.op.id, page.op.kind, row && String(row.id), row && row.author, row && row.text]
            const call = args.map(function(part) { return JSON.stringify(part) }).join(",")
            web.runJavaScript("window.loopframeGuide && window.loopframeGuide(" + call + ")",
                              WebEngineScript.ApplicationWorld, function(found) {
                if (found) page.attempts = 16
            })
        }
    }
}
