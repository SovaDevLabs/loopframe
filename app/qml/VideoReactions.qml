import QtQuick 2.15
import io.thp.pyotherside 1.5

Item {
    id: reactions
    property var profile
    property var clip
    property bool authenticated: false
    readonly property var liked: valueFor("like")
    readonly property var bookmarked: valueFor("bookmark")
    readonly property bool busy: operation !== null
    signal notice(string message)
    signal finished(string clipId, string kind, bool value)
    signal commentChecked(string clipId, var row)

    property var operation: null
    property var known: ({})
    property var order: []
    property var pending: ({})
    property int serial: 0
    property bool readerReady: false
    property bool checking: false
    property string checkMessage: ""
    onOperationChanged: {
        if (writeGrace) writeGrace.stop()
        checking = false
        checkMessage = ""
    }
    visible: busy

    function valueFor(kind) {
        if (!clip || !authenticated) return null
        const seen = known[String(clip.id)]
        if (seen && seen[kind] !== undefined) return seen[kind]
        const value = clip[kind === "like" ? "digged" : "collected"]
        return typeof value === "boolean" ? value : null
    }
    function remember(id, kind, value) {
        const map = Object.assign({}, known)
        const entry = Object.assign({}, map[id] || {})
        entry[kind] = value
        map[id] = entry
        const ids = order.filter(function(key) { return key !== id }).concat([id])
        if (ids.length > 64) delete map[ids.shift()]
        order = ids
        known = map
    }
    function reset() {
        operation = null
        pending = ({})
        known = ({})
        order = []
    }
    onAuthenticatedChanged: reset()
    function request(kind) { open(kind, null) }
    function requestComment(row) { open("comment", row) }
    function open(kind, row) {
        if (!authenticated) { notice("Войдите в TikTok."); return }
        if (operation || !clip || ["like","bookmark","comment"].indexOf(kind) < 0) return
        const id = String(clip.id)
        const url = String(clip.url)
        const match = /^https:\/\/www\.tiktok\.com\/@[\w.-]{1,32}\/video\/(\d{10,22})\/?$/.exec(url)
        if (!match || match[1] !== id) { notice("Не удалось определить ролик."); return }
        if (kind === "comment" && (!row || !/^\d{1,24}$/.test(String(row.id)))) return
        const key = id + "/" + kind + (row ? "/" + row.id : "")
        const ticket = ++serial
        pending[key] = ticket
        operation = {id:id, url:url, kind:kind, row:row, key:key, ticket:ticket}
    }
    function close(report) {
        const op = operation
        if (!op) return
        if (report) {
            if (!checking) {
                checking = true
                writeGrace.restart()
            }
            return
        }
        operation = null
        if (!op.reading) readState(op, false)
    }
    function readState(op, report) {
        if (!readerReady) {
            delete pending[op.key]
            checking = false
            if (report) checkMessage = "Не удалось проверить состояние реакции."
            return
        }
        op.reading = true
        const row = op.row || {}
        reader.call("tiktokcomments.reaction_state", [op.id, op.url, op.kind, String(row.id || ""),
                    String(row.cursor || "0"), String(row.parentId || "")], function(state) {
            if (pending[op.key] !== op.ticket) return
            op.reading = false
            const openHere = operation && operation.ticket === op.ticket
            if (!openHere) delete pending[op.key]
            const confirmed = state && typeof state.value === "boolean"
            const sameClip = clip && String(clip.id) === op.id
            if (op.kind === "comment") {
                commentChecked(op.id, {id:row.id, liked:confirmed ? state.value : null,
                                       likes:state && state.likes !== undefined ? state.likes : row.likes})
            } else {
                remember(op.id, op.kind, confirmed ? state.value : null)
                if (confirmed) finished(op.id, op.kind, state.value)
            }
            if (!report || !openHere) return
            checking = false
            if (!sameClip) { operation = null; delete pending[op.key]; return }
            if (!confirmed) {
                checkMessage = "TikTok не подтвердил состояние реакции."
                return
            }
            delete pending[op.key]
            operation = null
            if (op.kind === "bookmark") notice(state.value ? "Ролик в закладках TikTok." : "Ролика нет в закладках TikTok.")
            else notice(state.value ? "В TikTok стоит ваш лайк." : "В TikTok вашего лайка нет.")
        })
    }

    // Keep TikTok's page alive while its own gesture handler saves the change.
    Timer {
        id: writeGrace
        interval: 1000
        onTriggered: if (reactions.operation) reactions.readState(reactions.operation, true)
    }
    Python {
        id: reader
        Component.onCompleted: {
            addImportPath(Qt.resolvedUrl("."))
            importModule("tiktokcomments", function() { reactions.readerReady = true })
        }
        onError: {
            if (reactions.operation) reactions.operation.reading = false
            reactions.checking = false
            reactions.checkMessage = "Не удалось проверить состояние реакции."
        }
    }
    Loader {
        anchors.fill: parent
        active: reactions.busy && !!reactions.profile
        sourceComponent: ReactionPage {
            accountProfile: reactions.profile
            op: reactions.operation
            checking: reactions.checking
            checkMessage: reactions.checkMessage
            onCloseRequested: function(report) { reactions.close(report) }
        }
        onStatusChanged: if (status === Loader.Error) {
            if (reactions.operation) delete reactions.pending[reactions.operation.key]
            reactions.operation = null
            reactions.notice("Не удалось открыть TikTok.")
        }
    }
}
