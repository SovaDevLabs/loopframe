import QtQuick 2.15
import QtQuick.Layouts 1.15
import QtWebEngine 1.10
import Lomiri.Components 1.3 as Lomiri

Item {
    id: page
    property var accountProfile
    property bool signingIn: false
    property bool confirmed: false
    property bool needsIdentity: false
    property bool readerIdentity: false
    property bool checkedInitialRows: false
    property double confirmedAt: 0
    property bool saveDelayed: false
    property bool exitPrompt: false
    property bool checkNow: false
    property int authTicks: 0
    readonly property string qr: "https://www.tiktok.com/login/qrcode?lang=ru"
    readonly property string methods: "https://www.tiktok.com/login?lang=ru"
    property bool initialized: false
    property bool collecting: true
    property bool sampling: false
    onCollectingChanged: if (collecting) elapsed = 0
    property string notice: ""
    property int elapsed: 0
    signal cancelRequested()
    signal persistenceRequested()
    signal rowsReceived(var rows)
    signal batchFailed()

    // A signed-in page can supply its first videos in the HTML without
    // making a recommendation request for the background reader to observe.
    readonly property string initialRowsScript: [
        "(function () {",
        "if (location.origin !== 'https://www.tiktok.com' || !/^\\/(?:foryou\\/?)?$/.test(location.pathname)) return null;",
        "const tag = document.getElementById('__UNIVERSAL_DATA_FOR_REHYDRATION__');",
        "if (!tag) return document.readyState === 'loading' ? null : [];",
        "try {",
        "const scope = JSON.parse(tag.textContent).__DEFAULT_SCOPE__ || {};",
        "const user = (scope['webapp.app-context'] || {}).user || {};",
        "const uid = String(user.uid || user.user_id_str || user.user_id || '');",
        "const sec = user.secUid || user.sec_user_id;",
        "if (!/^[1-9]\\d{4,24}$/.test(uid) && !(typeof sec === 'string' && sec.length > 12 && sec.trim() === sec)) return [];",
        "const feed = scope['webapp.foryou.video'] || {};",
        "const rows = feed.itemList || feed.item_list;",
        "return Array.isArray(rows) ? rows.slice(0, 16) : [];",
        "} catch (_) { return []; }",
        "})()"
    ].join("\n")

    function allowed(input) {
        return /^(?:https:\/\/(?:[A-Za-z0-9-]+\.)*tiktok\.com(?:[\/?#]|$)|about:blank$)/i.test(String(input))
    }
    function begin(login) {
        signingIn = login
        initialized = true
        browser.url = login ? qr : "https://www.tiktok.com/foryou"
    }
    function confirmExit() {
        exitPrompt = true
        checkNow = true
    }

    Rectangle {
        anchors.fill: parent
        color: "#15221d"
        visible: page.signingIn
    }
    WebEngineView {
        id: browser
        anchors.fill: parent
        anchors.bottomMargin: page.signingIn ? authBar.height : 0
        visible: page.signingIn || page.collecting
        opacity: page.signingIn ? 1 : 0
        lifecycleState: page.signingIn || page.collecting ? WebEngineView.LifecycleState.Active : WebEngineView.LifecycleState.Frozen
        enabled: page.signingIn
        // Lomiri may expose the full physical width in Qt Quick logical units.
        zoomFactor: page.signingIn ? Math.max(1, Math.min(2.6, width / 440)) : 1
        settings.javascriptCanAccessClipboard: false
        settings.localContentCanAccessFileUrls: false
        settings.localContentCanAccessRemoteUrls: false
        settings.playbackRequiresUserGesture: true
        settings.autoLoadImages: page.signingIn
        settings.unknownUrlSchemePolicy: WebEngineSettings.DisallowUnknownUrlSchemes
        audioMuted: true
        profile: page.accountProfile
        userScripts: [
            WebEngineScript {
                name: "Loopframe session verification"
                injectionPoint: WebEngineScript.DocumentReady
                worldId: WebEngineScript.ApplicationWorld
                sourceUrl: Qt.resolvedUrl("AccountCheck.js")
            },
            WebEngineScript {
                name: "Loopframe recommendation metadata"
                injectionPoint: WebEngineScript.DocumentCreation
                worldId: WebEngineScript.MainWorld
                sourceUrl: Qt.resolvedUrl("RecommendationPage.js")
            }
        ]
        onNavigationRequested: function(request) {
            if (request.isMainFrame && !page.allowed(request.url))
                request.action = WebEngineNavigationRequest.IgnoreRequest
        }
        onNewViewRequested: function(request) {
            if (page.signingIn && request.userInitiated && page.allowed(request.requestedUrl))
                browser.url = request.requestedUrl
        }
        onLoadingChanged: function(request) {
            if (request.status === WebEngineView.LoadFailedStatus) {
                if (page.signingIn)
                    page.notice = qsTr("Страница входа не загрузилась.")
                else
                    page.batchFailed()
            }
        }
        onRenderProcessTerminated: {
            if (page.signingIn) page.notice = qsTr("Страница входа закрылась.")
            else page.batchFailed()
        }
        onJavaScriptConsoleMessage: function(level, message, lineNumber, sourceId) {}
    }
    Timer {
        interval: page.signingIn ? 900 : 650
        running: page.initialized && (page.signingIn || page.collecting)
        repeat: true
        onTriggered: {
            if (page.signingIn) {
                if (++page.authTicks % 3 || !page.allowed(browser.url)) return
                if (page.confirmed) {
                    if (Date.now() - page.confirmedAt > 25000) {
                        page.saveDelayed = true
                        page.notice = qsTr("TikTok подтвердил вход, но сеанс ещё не сохранён. Проверьте ещё раз.")
                    } else {
                        page.persistenceRequested()
                    }
                    return
                }
                const loginRoute = /\/login(?:[\/?#]|$)/.test(String(browser.url))
                if (loginRoute && !page.checkNow && page.authTicks % 12) return
                browser.runJavaScript("window.loopframeAccountState && window.loopframeAccountState()",
                                      WebEngineScript.ApplicationWorld, function(state) {
                    if (state === "confirmed") {
                        page.confirmed = true
                        page.confirmedAt = Date.now()
                        page.exitPrompt = false
                        page.notice = qsTr("TikTok подтвердил вход. Сохраняем сеанс…")
                        page.persistenceRequested()
                    } else if (page.checkNow && state === "guest") {
                        page.notice = qsTr("TikTok пока не подтвердил вход.")
                        page.checkNow = false
                    } else if (page.checkNow && state === "unavailable") {
                        page.notice = qsTr("Не удалось проверить вход. Попробуйте ещё раз.")
                        page.checkNow = false
                    }
                })
                return
            }
            if (++page.elapsed > 60) {
                page.batchFailed()
                return
            }
            if (page.needsIdentity && !page.checkedInitialRows && !page.sampling && page.elapsed % 3 === 1) {
                page.sampling = true
                browser.runJavaScript(page.initialRowsScript, WebEngineScript.ApplicationWorld, function(rows) {
                    page.sampling = false
                    if (!Array.isArray(rows)) return
                    page.checkedInitialRows = true
                    if (rows.length) {
                        page.readerIdentity = true
                        page.rowsReceived(rows)
                    }
                })
                return
            }
            if (page.needsIdentity && !page.readerIdentity) {
                browser.runJavaScript("window.loopframeAccountState && window.loopframeAccountState()",
                                      WebEngineScript.ApplicationWorld, function(state) {
                    if (state === "confirmed") page.readerIdentity = true
                })
                return
            }
            if (page.sampling) return
            page.sampling = true
            browser.runJavaScript("window.loopframeRecommended && window.loopframeRecommended(" + (page.elapsed % 2 === 0) + ")", function(rows) {
                page.sampling = false
                if (rows && rows.length) page.rowsReceived(rows)
            })
        }
    }
    Rectangle {
        id: authBar
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        visible: page.signingIn
        color: "#15221d"
        height: controls.implicitHeight + units.gu(1.8)
        ColumnLayout {
            id: controls
            anchors.centerIn: parent
            width: parent.width - units.gu(2.4)
            spacing: units.gu(0.6)
            Text {
                Layout.fillWidth: true
                font.pixelSize: units.gu(1.75)
                color: "#f1f5e9"
                wrapMode: Text.Wrap
                text: page.exitPrompt ? qsTr("Вернуться в ленту до сохранения входа?") :
                      page.notice || qsTr("Подтвердите вход в TikTok.")
            }
            RowLayout {
                Layout.fillWidth: true
                DeckButton {
                    Layout.fillWidth: true
                    compact: true
                    enabled: page.exitPrompt || !page.confirmed || page.saveDelayed
                    text: page.exitPrompt ? qsTr("Продолжить вход") :
                          /\/login\/qrcode/.test(String(browser.url)) ? qsTr("Другой способ") : qsTr("QR-код")
                    onClicked: {
                        if (page.exitPrompt) page.exitPrompt = false
                        else {
                            page.notice = ""
                            page.saveDelayed = false
                            page.confirmed = false
                            browser.url = /\/login\/qrcode/.test(String(browser.url)) ? page.methods : page.qr
                        }
                    }
                }
                DeckButton {
                    Layout.fillWidth: true
                    compact: true
                    highlightedAction: true
                    enabled: page.exitPrompt || !page.confirmed || page.saveDelayed
                    text: page.exitPrompt ? qsTr("Вернуться в ленту") : qsTr("Проверить вход")
                    onClicked: {
                        if (page.exitPrompt) page.cancelRequested()
                        else {
                            page.checkNow = true
                            page.saveDelayed = false
                            page.confirmedAt = Date.now()
                            page.notice = qsTr("Проверяем вход…")
                            page.persistenceRequested()
                        }
                    }
                }
            }
        }
    }
}
