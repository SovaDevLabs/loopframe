import QtQuick 2.15
import QtQuick.Layouts 1.15
import QtWebEngine 1.10
import Lomiri.Components 1.3 as Lomiri

Item {
    id: inbox
    objectName: "inboxPanel"
    property var accountProfile
    readonly property url messagesUrl: "https://www.tiktok.com/messages?lang=ru"
    property bool streakHelp: false
    property bool signInNeeded: false
    property string problem: ""
    signal closeRequested()
    signal signInRequested()

    readonly property real keyboardInset: Qt.inputMethod.visible && Qt.inputMethod.keyboardRectangle.y > 0
        && Qt.inputMethod.keyboardRectangle.height > 0
        ? Math.max(0, mapToItem(null, 0, height).y - Qt.inputMethod.keyboardRectangle.y) : 0

    function back() {
        if (streakHelp) streakHelp = false
        else if (Qt.inputMethod.visible) Qt.inputMethod.hide()
        else if (reader.item && reader.item.canGoBack) reader.item.goBack()
        else closeRequested()
    }

    function allowed(input) {
        return /^(?:https:\/\/(?:[A-Za-z0-9-]+\.)*tiktok\.com(?:[\/?#]|$)|about:blank$)/i.test(String(input))
    }

    Loader {
        id: reader
        anchors.fill: parent
        anchors.topMargin: toolbar.height
        anchors.bottomMargin: inbox.keyboardInset
        active: !!inbox.accountProfile && !inbox.signInNeeded
        sourceComponent: WebEngineView {
            id: browser
            objectName: "inboxWebsite"
            profile: inbox.accountProfile
            url: inbox.messagesUrl
            // Leave room for both columns of the desktop inbox in portrait.
            zoomFactor: Math.max(0.5, Math.min(1.6, width / 820))
            settings.javascriptCanAccessClipboard: false
            settings.localContentCanAccessFileUrls: false
            settings.localContentCanAccessRemoteUrls: false
            settings.playbackRequiresUserGesture: true
            settings.unknownUrlSchemePolicy: WebEngineSettings.DisallowUnknownUrlSchemes
            onUrlChanged: {
                if (/^https:\/\/(?:www\.)?tiktok\.com\/login(?:[\/?#]|$)/i.test(String(url)))
                    inbox.signInNeeded = true
            }
            onNavigationRequested: function(request) {
                if (request.isMainFrame && !inbox.allowed(request.url))
                    request.action = WebEngineNavigationRequest.IgnoreRequest
            }
            onNewViewRequested: function(request) {
                if (request.userInitiated && inbox.allowed(request.requestedUrl))
                    browser.url = request.requestedUrl
            }
            onLoadingChanged: function(request) {
                if (request.status === WebEngineView.LoadFailedStatus)
                    inbox.problem = qsTr("Не удалось загрузить сообщения TikTok.")
                else if (request.status === WebEngineView.LoadStartedStatus)
                    inbox.problem = ""
            }
            onRenderProcessTerminated: inbox.problem = qsTr("Страница сообщений закрылась.")
            onJavaScriptConsoleMessage: function(level, message, lineNumber, sourceId) {}
        }
    }

    Rectangle {
        id: toolbar
        anchors.left: parent.left
        anchors.right: parent.right
        height: Qt.inputMethod.visible ? 0 : bar.implicitHeight + units.gu(0.6)
        visible: height > 0
        color: "#172019"
        RowLayout {
            id: bar
            anchors.centerIn: parent
            width: parent.width - units.gu(2)
            spacing: units.gu(1)
            DeckButton {
                compact: true
                implicitHeight: units.gu(4.5)
                Layout.fillWidth: true
                text: inbox.streakHelp ? qsTr("К чатам") : qsTr("Об огоньках")
                onClicked: inbox.streakHelp = !inbox.streakHelp
            }
            DeckButton {
                compact: true
                implicitHeight: units.gu(4.5)
                Layout.fillWidth: true
                text: qsTr("В браузере")
                Accessible.name: qsTr("Открыть сообщения TikTok в системном браузере")
                onClicked: Qt.openUrlExternally(inbox.messagesUrl)
            }
        }
    }

    Rectangle {
        anchors.fill: reader
        color: "#172019"
        visible: inbox.streakHelp || inbox.signInNeeded || !!inbox.problem
        MouseArea { anchors.fill: parent }
        ColumnLayout {
            anchors.centerIn: parent
            width: Math.min(parent.width - units.gu(4), units.gu(50))
            spacing: units.gu(2)
            Text {
                Layout.fillWidth: true
                text: inbox.streakHelp
                    ? qsTr("Обменивайтесь сообщениями в одном чате три дня подряд, чтобы начать серию. Дальше переписывайтесь каждый день. Значок и число дней показывает сам TikTok, если они доступны в этом чате.")
                    : inbox.signInNeeded ? qsTr("Чтобы открыть сообщения, войдите в TikTok.")
                    : inbox.problem
                color: "#f4f6ed"
                font.pixelSize: units.gu(2)
                wrapMode: Text.Wrap
            }
            DeckButton {
                Layout.fillWidth: true
                highlightedAction: true
                text: inbox.streakHelp ? qsTr("Вернуться к сообщениям") :
                      inbox.signInNeeded ? qsTr("Войти в TikTok") : qsTr("Попробовать ещё раз")
                onClicked: {
                    if (inbox.streakHelp) inbox.streakHelp = false
                    else if (inbox.signInNeeded) inbox.signInRequested()
                    else if (reader.item) {
                        inbox.problem = ""
                        reader.item.reload()
                    }
                }
            }
        }
    }
}
