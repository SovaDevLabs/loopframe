const assert = require("node:assert/strict")
const { readFileSync } = require("node:fs")
const path = require("node:path")
const vm = require("node:vm")
const test = require("node:test")

const queue = vm.createContext({})
const library = readFileSync(path.join(__dirname, "../app/qml/FeedQueue.js"), "utf8")
vm.runInContext(library.replace(/^\.pragma library/, ""), queue)
const [a, b, c, d] = ["a", "b", "c", "d"].map(id => ({ id }))
const current = state => state.clips[state.index]
const forward = state => queue.move(state, 1, null, [])

test("forward remains available at the live edge and back undoes a wrap", () => {
    let s = queue.append(queue.empty(), [a, b, c])
    for (const expected of [b, c, a, b, c]) {
        s = forward(s)
        assert.equal(current(s), expected)
    }
    for (const expected of [b, a, c, b, a]) {
        s = queue.move(s, -1, null, [])
        assert.equal(current(s), expected)
    }
    assert.equal(queue.neighbor(s, -1, []), null)
})

test("a batch arriving mid-animation waits until the next swipe", () => {
    let s = forward(queue.append(queue.empty(), [a, b]))
    const displayed = queue.neighbor(s, 1, [])
    s = queue.append(s, [b, c, c, d])
    assert.equal(current(s), b)
    s = queue.move(s, 1, displayed, [])
    assert.equal(current(s), a)
    assert.equal(current(forward(s)), c)
    assert.equal(current(forward(forward(s))), d)
})

test("public reserve fills a short list and the history stays bounded", () => {
    const cached = [b, c]
    let s = queue.append(queue.empty(), [a])
    assert.equal(queue.neighbor(s, 1, cached), b)
    assert.equal(queue.neighbor(s, 2, cached), c)
    for (let i = 0; i < 80; ++i) {
        const old = current(s)
        s = queue.move(s, 1, null, cached)
        assert.notEqual(current(s), old)
    }
    assert.equal(s.clips.length, 25)
    s = queue.append(s, [d])
    assert.equal(current(forward(s)), d)
    assert.equal(current(forward(queue.append(queue.empty(), [a]))), a)
})
