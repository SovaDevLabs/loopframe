import QtQuick 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15
import QtQuick.Window 2.15
import Lomiri.Components 1.3 as Lomiri
import io.thp.pyotherside 1.5

Rectangle {
    id: panel
    property var clip
    readonly property string activeId: clip ? String(clip.id) : ""
    readonly property real keyboardInset: Qt.inputMethod.visible && Qt.inputMethod.keyboardRectangle.height > 0 && Qt.inputMethod.keyboardRectangle.y > 0 ? Math.max(0, mapToItem(null, 0, height).y - Qt.inputMethod.keyboardRectangle.y) : 0
    property var accountProfile
    property bool authenticated: false
    property bool pythonReady: false
    property var rows: []
    property string cursor: "0"
    property bool more: false
    property bool busy: false
    property bool publishing: false
    property bool reactionBusy: false
    property bool writerNeeded: false
    property string pendingText: ""
    property string notice: ""
    property string readError: ""
    property string parentId: ""
    property string replyHeading: ""
    property var threadSnapshot: null
    property int generation: 0
    signal closeRequested()
    signal signInRequested()
    signal likeRequested(var row)

    function updateReaction(changed) {
        rows = rows.map(function(row) {
            return row.id === changed.id ? Object.assign({}, row, changed) : row
        })
    }
    color: "#172019"
    focus: true

    function reload() {
        ++generation
        busy = false; rows = []; cursor = "0"; more = false; readError = ""
        if (clip && pythonReady) loadRows()
    }
    function loadRows() {
        if (!pythonReady || !clip || busy) return
        busy = true; readError = ""
        const page = generation
        const videoId = clip.id
        const next = cursor
        py.call("tiktokcomments.page", [videoId, next, parentId], function(result) {
            if (page !== generation || !clip || clip.id !== videoId) return
            busy = false
            if (!result || result.error) {
                readError = result ? result.error : "Не удалось получить комментарии."
                return
            }
            const known = {}
            rows.forEach(function(r) { known[r.id] = true })
            const added = result.rows.filter(function(r){
                if (known[r.id]) return false
                known[r.id] = true
                return true
            })
            rows = rows.concat(added)
            cursor = result.cursor
            more = result.more
        })
    }
    function showReplies(row) {
        if (publishing) return
        threadSnapshot = {rows:rows, cursor:cursor, more:more, y:list.contentY}
        parentId = row.id; replyHeading = row.author
        reload()
        list.positionViewAtBeginning()
    }
    function back() {
        if (publishing) return
        if (!parentId) { closeRequested(); return }
        ++generation
        parentId = ""; replyHeading = ""; busy = false; readError = ""
        rows = threadSnapshot.rows; cursor = threadSnapshot.cursor; more = threadSnapshot.more
        const previousY = threadSnapshot.y
        threadSnapshot = null
        Qt.callLater(function() { list.contentY = previousY })
    }
    function sendComment() {
        if (!clip || !authenticated || publishing || !input.text.trim()) return
        Qt.inputMethod.hide()
        notice = ""; pendingText = input.text.trim(); publishing = true
        writerNeeded = true
        if (writer.item) writer.item.start(pendingText)
    }
    function resetWriter() {
        pendingText = ""; publishing = false
        // Defer loader destruction until the completed WebEngine callback has returned.
        Qt.callLater(function() { writerNeeded = false })
    }
    onActiveIdChanged: {
        parentId = ""; threadSnapshot = null; writerNeeded = false; publishing = false
        pendingText = ""; notice = ""
        if (input) input.text = ""
        reload()
    }
    Python {
        id: py
        Component.onCompleted: {
            addImportPath(Qt.resolvedUrl("."))
            importModule("tiktokcomments", function() { panel.pythonReady = true; panel.reload() })
        }
        onError: { panel.busy = false; panel.readError = "Не удалось загрузить модуль комментариев." }
    }
    Loader {
        id: writer
        width: Math.max(panel.width, 860); height: Math.max(panel.height, 720)
        active: panel.writerNeeded && !!panel.accountProfile && !!panel.clip
        sourceComponent: Component {
            CommentPublisher {
                accountProfile: panel.accountProfile
                clipId: panel.clip ? panel.clip.id : ""
                clipUrl: panel.clip ? panel.clip.url : ""
                onCompleted: function(row) {
                    panel.rows = [row].concat(panel.rows.filter(function(r){return r.id !== row.id}))
                    panel.notice = "Комментарий опубликован."; input.text = ""
                    panel.resetWriter()
                    list.positionViewAtBeginning()
                }
                onFailed: function(message) { panel.notice = message; panel.resetWriter() }
            }
        }
        onLoaded: if (panel.publishing) item.start(panel.pendingText)
        onStatusChanged: if (status === Loader.Error) {
            panel.notice = "Не удалось открыть форму комментария."; panel.resetWriter()
        }
    }
    Timer {
        interval: 12000
        running: panel.publishing && !writer.item
        onTriggered: { panel.notice = "Профиль TikTok недоступен. Повторите вход."; panel.resetWriter() }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: units.gu(1.6)
        anchors.bottomMargin: units.gu(1.6) + panel.keyboardInset
        spacing: units.gu(1)
        RowLayout {
            Layout.fillWidth: true
            DeckButton {
                text: "‹"; Accessible.name: panel.parentId ? "К комментариям" : "Закрыть комментарии"
                enabled: !panel.publishing
                onClicked: panel.back()
            }
            Text {
                Layout.fillWidth: true; color: "#f6f7ee"; font.pixelSize: units.gu(2.6)
                font.weight: Font.DemiBold; elide: Text.ElideRight; textFormat: Text.PlainText
                text: panel.parentId ? "Ответы · " + panel.replyHeading : "Комментарии"
            }
            DeckButton {
                text: "↻"; Accessible.name: "Обновить комментарии"
                enabled: !panel.busy && !panel.publishing
                onClicked: panel.reload()
            }
        }
        ListView {
            id: list
            Layout.fillWidth: true; Layout.fillHeight: true
            model: panel.rows; clip: true; spacing: units.gu(.8)
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ScrollBar {}
            delegate: Rectangle {
                width: ListView.view.width; height: body.implicitHeight + units.gu(2.6)
                color: "#223027"; radius: units.gu(1.4)
                Column {
                    id: body
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: parent.left; anchors.right: parent.right; anchors.margins: units.gu(1.5)
                    spacing: units.gu(.5)
                    Text { width: parent.width; text: modelData.author; font.weight: Font.DemiBold; color: "#c5e0b0"; elide: Text.ElideRight; font.pixelSize: units.gu(1.85); textFormat: Text.PlainText }
                    Text { width: parent.width; text: modelData.text; wrapMode: Text.Wrap; color: "#f3f5ef"; font.pixelSize: units.gu(2); textFormat: Text.PlainText }
                    Row {
                        spacing: units.gu(.8)
                        DeckButton {
                            objectName: "commentLikeButton"
                            compact: true; highlightedAction: panel.authenticated && modelData.liked === true
                            text: (highlightedAction ? "♥" : "♡") +
                                  (modelData.likes === undefined || modelData.likes === null ? "" : " " + modelData.likes)
                            Accessible.name: highlightedAction ? "Снять лайк комментария в TikTok" : "Поставить лайк комментарию в TikTok"
                            enabled: !panel.publishing && !panel.reactionBusy
                            onClicked: panel.likeRequested(modelData)
                        }
                        DeckButton {
                            visible: !panel.parentId && modelData.replies > 0
                            text: "Ответы · " + modelData.replies; compact: true
                            enabled: !panel.publishing && !panel.busy
                            onClicked: panel.showReplies(modelData)
                        }
                    }
                }
            }
            footer: Column {
                width: list.width; spacing: units.gu(.6)
                Text {
                    width: parent.width; wrapMode: Text.Wrap; font.pixelSize: units.gu(2)
                    color: panel.readError ? "#f2c4a6" : "#cddbc9"; horizontalAlignment: Text.AlignHCenter
                    visible: !!text
                    text: panel.readError || (panel.busy ? "Загрузка…" : !panel.rows.length ? (panel.parentId ? "Ответов пока нет" : "Комментариев пока нет") : "")
                }
                DeckButton {
                    anchors.horizontalCenter: parent.horizontalCenter
                    visible: !panel.busy && (!!panel.readError || panel.more)
                    text: panel.readError ? "Повторить" : "Показать ещё"
                    onClicked: panel.loadRows()
                }
            }
        }
        Text {
            visible: !!panel.notice; Layout.fillWidth: true; color: "#dfebd8"; text: panel.notice
            font.pixelSize: units.gu(1.9); wrapMode: Text.Wrap; textFormat: Text.PlainText
        }
        RowLayout {
            visible: !panel.parentId && panel.authenticated; Layout.fillWidth: true; spacing: units.gu(1)
            TextField {
                id: input
                Layout.fillWidth: true; Layout.preferredHeight: units.gu(6.3)
                placeholderText: "Комментарий"; Accessible.name: placeholderText
                font.pixelSize: units.gu(2); readOnly: panel.publishing
                selectByMouse: true
                // The publish button is the only control that sends a comment.
                onAccepted: Qt.inputMethod.hide()
            }
            DeckButton {
                text: panel.publishing ? "Отправка…" : "Отправить"
                highlightedAction: true; compact: true
                enabled: !!input.text.trim() && !panel.publishing
                onClicked: panel.sendComment()
            }
        }
        DeckButton {
            Layout.fillWidth: true; visible: !panel.parentId && !panel.authenticated
            highlightedAction: true; text: "Войти и написать комментарий"
            onClicked: panel.signInRequested()
        }
    }
}
