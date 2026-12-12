import QtQuick 2.15
import QtQuick.Layouts 1.15
import QtQuick.Controls 2.15
import Lomiri.Components 1.3 as Lomiri
import io.thp.pyotherside 1.5

Item {
    id: panel
    property var accountProfile
    property bool authenticated: false
    property string kind: "posts"
    readonly property string sectionTitle: kind === "likes" ? "Понравившиеся" : kind === "bookmarks" ? "Закладки" : "Мои публикации"
    property var clips: []
    property bool hasMore: false
    property bool busy: false
    property string errorText: ""
    property string handle: ""
    property string cursor: "0"
    property int generation: 0
    property bool opened: false
    property bool pythonReady: false
    property bool readerActive: false
    property bool decoding: false
    property bool requestAdvance: false
    property var seen: ({})
    property int skippedPages: 0
    signal playRequested(int index)
    signal loginRequested()

    function clear() {
        ++generation
        opened = false
        readerActive = false
        decoding = false
        busy = false
        hasMore = false
        errorText = ""
        handle = ""
        cursor = "0"
        seen = {}
        clips = []
        displayed.clear()
        skippedPages = 0
    }
    function open(section) {
        clear()
        kind = section === "likes" || section === "bookmarks" ? section : "posts"
        opened = true
        if (authenticated) {
            hasMore = true
            if (pythonReady) more()
        }
    }
    function more() {
        if (!opened || !authenticated || !hasMore || busy || !pythonReady) return
        busy = true
        errorText = ""
        skippedPages = 0
        requestAdvance = cursor !== "0"
        if (!readerActive) fetchNative()
    }
    function fetchNative() {
        const run = generation
        py.call("profilevideos.page", [kind, cursor, handle], function(result) {
            if (run !== generation) return
            if (!result || result.error) {
                fail(result && result.error || "Не удалось получить список видео.")
                return
            }
            handle = result.handle
            if (result.reader) {
                readerActive = true
                timeout.restart()
            } else accept(result, false)
        })
    }
    function accept(result, fromPage) {
        if (!result || result.error) {
            fail(result && result.error || "Не удалось получить ролики.")
            return
        }
        const fresh = []
        result.clips.forEach(function(clip) {
            if (seen[clip.id]) return
            seen[clip.id] = true
            fresh.push(clip)
            displayed.append({creator: clip.author, caption: clip.description, imageUrl: clip.cover})
        })
        const previous = cursor
        cursor = result.cursor
        hasMore = result.hasMore === true
        if (fresh.length) clips = clips.concat(fresh)
        if (!hasMore) readerActive = false
        if (!fresh.length && hasMore && ++skippedPages < 4) {
            if (fromPage) requestAdvance = true
            else if (cursor !== previous) { fetchNative(); return }
            if (fromPage) return
        }
        if (!fresh.length && hasMore)
            errorText = "На этой странице нет новых видео."
        busy = false
    }
    function fail(message) {
        busy = false
        decoding = false
        readerActive = false
        errorText = message
    }
    onAuthenticatedChanged: {
        if (opened && authenticated) open(kind)
        else if (!authenticated) clear()
    }
    Python {
        id: py
        Component.onCompleted: {
            addImportPath(Qt.resolvedUrl("."))
            importModule("profilevideos", function() {
                panel.pythonReady = true
                if (panel.opened && panel.authenticated && panel.hasMore) panel.more()
            })
        }
        onError: panel.fail("Не удалось запустить загрузку профиля.")
    }
    Timer {
        id: timeout
        interval: 38000
        running: panel.readerActive && panel.busy
        onTriggered: panel.fail("TikTok долго загружает список. Попробуйте ещё раз.")
    }
    Loader {
        anchors.fill: parent
        active: panel.readerActive && !!panel.accountProfile
        sourceComponent: Component {
            ProfileListReader {
                profile: panel.accountProfile
                kind: panel.kind
                handle: panel.handle
                reading: panel.busy && !panel.decoding
                advance: panel.requestAdvance
                onPageFound: function(data) {
                    const run = panel.generation
                    panel.decoding = true
                    py.call("profilevideos.decode_page", [panel.kind, panel.handle, data], function(result) {
                        if (run !== panel.generation || !panel.readerActive) return
                        panel.decoding = false
                        panel.accept(result, true)
                    })
                }
                onFailed: function(message) { panel.fail(message) }
            }
        }
        onStatusChanged: if (status === Loader.Error) panel.fail("Не удалось открыть список TikTok.")
    }

    ListModel { id: displayed }
    ColumnLayout {
        anchors.fill: parent
        anchors.margins: units.gu(1.6)
        spacing: units.gu(1.2)
        RowLayout {
            visible: panel.authenticated
            spacing: units.gu(0.65)
            Layout.fillWidth: true
            Repeater {
                model: [{kind:"posts", title:"Свои"}, {kind:"likes", title:"Лайки"}, {kind:"bookmarks", title:"Закладки"}]
                DeckButton {
                    Layout.fillWidth: true
                    compact: true
                    highlightedAction: panel.kind === modelData.kind
                    text: modelData.title
                    onClicked: if (panel.kind !== modelData.kind) panel.open(modelData.kind)
                }
            }
        }
        RowLayout {
            visible: panel.authenticated && !!panel.handle
            Layout.fillWidth: true
            Text {
                Layout.fillWidth: true; color: "#d0dccf"
                text: "@" + panel.handle; textFormat: Text.PlainText
                elide: Text.ElideRight; font.pixelSize: units.gu(2.1)
            }
            DeckButton {
                text: "Обновить"; compact: true; enabled: !panel.busy
                onClicked: panel.open(panel.kind)
            }
        }
        Text {
            visible: !!text
            Layout.fillWidth: true; wrapMode: Text.Wrap
            color: panel.errorText ? "#efbe9e" : "#cddbc9"; font.pixelSize: units.gu(2)
            text: !panel.authenticated ? "Войдите в TikTok, чтобы посмотреть свои видео." :
                  panel.errorText || (!panel.busy && !panel.hasMore && !panel.clips.length ?
                    (panel.kind === "posts" ? "Пока нет доступных видео." : panel.kind === "likes" ?
                     "Пока нет понравившихся видео." : "В закладках пока нет видео.") : "")
        }
        DeckButton {
            visible: !panel.authenticated
            text: "Войти"; highlightedAction: true; onClicked: panel.loginRequested()
        }
        ListView {
            id: list
            visible: panel.authenticated
            Layout.fillWidth: true; Layout.fillHeight: true
            clip: true; spacing: units.gu(0.65)
            model: displayed
            delegate: ItemDelegate {
                width: ListView.view.width
                height: units.gu(10)
                padding: units.gu(0.65)
                onClicked: panel.playRequested(index)
                Accessible.name: model.creator + " " + model.caption
                background: Rectangle { radius: units.gu(1.2); color: parent.down ? "#465d4a" : "#253128" }
                contentItem: RowLayout {
                    spacing: units.gu(1.3)
                    Rectangle {
                        Layout.preferredWidth: units.gu(6.7); Layout.fillHeight: true; color: "#111813"; radius: units.gu(0.5); clip: true
                        Image { id: thumb; anchors.fill: parent; source: model.imageUrl || ""; asynchronous: true; sourceSize.width: units.gu(8); fillMode: Image.PreserveAspectCrop }
                        Text { anchors.centerIn: parent; visible: thumb.status !== Image.Ready; text: "▶"; color: "#ced9c6"; font.pixelSize: units.gu(2.2) }
                    }
                    ColumnLayout {
                        Layout.fillWidth: true; spacing: units.gu(0.25)
                        Text { Layout.fillWidth: true; color: "#f6f7ee"; text: model.creator; font.weight: Font.DemiBold; font.pixelSize: units.gu(2); elide: Text.ElideRight; textFormat: Text.PlainText }
                        Text { Layout.fillWidth: true; visible: !!text; color: "#c5d0c5"; text: model.caption; maximumLineCount: 2; wrapMode: Text.Wrap; elide: Text.ElideRight; font.pixelSize: units.gu(1.65); textFormat: Text.PlainText }
                    }
                }
            }
        }
        DeckButton {
            visible: panel.authenticated && (panel.hasMore || panel.busy || !!panel.errorText)
            Layout.fillWidth: true; enabled: !panel.busy
            text: panel.busy ? "Загрузка…" : panel.errorText ? "Повторить" : "Ещё видео"
            onClicked: {
                if (!panel.hasMore || (!panel.clips.length && panel.errorText)) panel.open(panel.kind)
                else panel.more()
            }
        }
        Item { visible: !panel.authenticated; Layout.fillHeight: true }
    }
}
