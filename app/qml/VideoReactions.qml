import QtQuick 2.15
import io.thp.pyotherside 1.5

Item {
    id: reactions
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
    property bool ready: false
    visible: false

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
        known = ({})
        order = []
    }
    onAuthenticatedChanged: reset()
    function request(kind) { change(kind, null) }
    function requestComment(row) { change("comment", row) }
    function change(kind, row) {
        if (!authenticated) { notice("Войдите в TikTok."); return }
        if (!ready) { notice("Модуль реакций ещё загружается."); return }
        if (operation || !clip || ["like","bookmark","comment"].indexOf(kind) < 0) return
        const id = String(clip.id)
        const url = String(clip.url)
        const desired = row ? row.liked !== true : valueFor(kind) !== true
        const target = {id:id}
        operation = target
        nativeApi.call("reactions.set_reaction", [id, url, kind, desired, row ? String(row.id) : "",
                       String(row && row.cursor || "0"), String(row && row.parentId || "")], function(result) {
            if (operation !== target) return
            operation = null
            if (result && result.confirmed !== undefined) {
                const state = typeof result.value === "boolean" ? result.value : null
                if (row) commentChecked(id, {id:row.id, liked:state,
                                            likes:typeof result.likes === "number" ? result.likes : row.likes})
                else {
                    remember(id, kind, state)
                    if (state !== null) finished(id, kind, state)
                }
            }
            if (clip && String(clip.id) === id)
                notice(result && result.message || "Не удалось проверить реакцию в TikTok.")
        })
    }

    Python {
        id: nativeApi
        Component.onCompleted: {
            addImportPath(Qt.resolvedUrl("."))
            importModule("reactions", function() { reactions.ready = true })
        }
        onError: {
            reactions.operation = null
            reactions.notice("Не удалось проверить реакцию в TikTok.")
        }
    }
}
