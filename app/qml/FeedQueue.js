.pragma library

function empty() { return {clips: [], index: -1} }

function append(state, incoming) {
    const seen = {}
    state.clips.forEach(function(c) { seen[c.id] = true })
    const added = incoming.filter(function(c) {
        if (!c || !c.id || seen[c.id]) return false
        seen[c.id] = true
        return true
    })
    if (!added.length) return state
    return {clips: state.clips.concat(added), index: Math.max(state.index, 0)}
}

function neighbor(state, step, reserve) {
    const pos = state.index + step
    if (state.index < 0 || pos < 0) return null
    if (pos < state.clips.length) return state.clips[pos]
    // At the live edge offer an unvisited cached post, then the least
    // recently visited post. The current clip is last when alternatives exist.
    const seen = {}, replay = [], extra = []
    for (let i = state.clips.length - 1; i >= 0; --i) {
        const c = state.clips[i]
        if (!seen[c.id]) { seen[c.id] = true; replay.unshift(c) }
    }
    reserve.forEach(function(c) {
        if (!seen[c.id]) { seen[c.id] = true; extra.push(c) }
    })
    const rotation = extra.concat(replay)
    return rotation[(pos - state.clips.length) % rotation.length]
}

function move(state, step, target, reserve) {
    const next = target || neighbor(state, step, reserve)
    if (!next) return state
    const pos = state.index + step
    if (pos < 0) return state
    let clips = state.clips
    if (!clips[pos] || clips[pos].id !== next.id) {
        // A batch can arrive during an outgoing animation. Commit the
        // displayed neighbor, keeping all new arrivals for subsequent swipes.
        clips = clips.slice()
        clips.splice(pos, 0, next)
    }
    const trim = Math.max(0, pos - 24)
    return {clips: trim ? clips.slice(trim) : clips, index: pos - trim}
}
