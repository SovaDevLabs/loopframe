import QtQuick 2.15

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

    property var operation: null
    property var known: ({})
    property var order: []

    width: 1000
    height: 1200
    visible: false

    function valueFor(kind) {
        if (!clip || !authenticated) return null
        const seen = known[String(clip.id)]
        if (seen && seen[kind] !== undefined) return seen[kind]
        const value = clip[kind === "like" ? "digged" : "collected"]
        return typeof value === "boolean" ? value : null
    }
    function remember(id, kind, value) {
        const map = Object.assign({},known)
        const entry = Object.assign({},map[id] || {})
        entry[kind] = value
        map[id] = entry
        const ids = order.filter(function(key) { return key !== id }).concat([id])
        if (ids.length > 64) delete map[ids.shift()]
        order = ids
        known = map
    }
    function reset() {
        operation = null
        known = ({})
        order = []
    }
    onAuthenticatedChanged: reset()
    function request(kind) {
        if (!authenticated) { notice("Войдите в TikTok."); return }
        if (operation || !clip || (kind !== "like" && kind !== "bookmark")) return
        const id = String(clip.id)
        const url = String(clip.url)
        const match = /^https:\/\/www\.tiktok\.com\/@[\w.-]{1,32}\/video\/(\d{10,22})\/?$/.exec(url)
        if (!match || match[1] !== id) { notice("Не удалось определить ролик."); return }
        // A neutral button means add. If TikTok already has that reaction,
        // report its existing state and leave it enabled.
        operation = {id:id,url:url,kind:kind,desired:valueFor(kind) !== true}
    }
    function settle(ok, message, confirmedValue) {
        const op = operation
        if (!op) return
        if (ok) {
            remember(op.id,op.kind,op.desired)
            finished(op.id,op.kind,op.desired)
        } else {
            remember(op.id,op.kind,typeof confirmedValue === "boolean" ? confirmedValue : null)
        }
        notice(message)
        operation = null
    }
    Timer {
        interval: 38000
        running: reactions.busy
        onTriggered: reactions.settle(false,"TikTok не подтвердил действие. Проверьте подключение и состояние ролика.")
    }
    Loader {
        id: actionPage
        anchors.fill: parent
        active: reactions.busy && !!reactions.profile
        sourceComponent: Component {
            ReactionPage { profile: reactions.profile; op: reactions.operation }
        }
        onLoaded: item.begin()
        onStatusChanged: if (status === Loader.Error)
            reactions.settle(false,"Не удалось открыть действия TikTok.")
    }
    Connections {
        target: actionPage.item
        function onResult(ok, message, confirmedValue) {
            const op = reactions.operation
            Qt.callLater(function() {
                if (op && reactions.operation === op) reactions.settle(ok,message,confirmedValue)
            })
        }
    }
}
