/* Exercise the guide with no network or access to a TikTok account. */
const {test} = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const script = fs.readFileSync(path.join(__dirname, "../app/qml/ReactionBridge.js"), "utf8");
const id = "6718335390845095173", cid = "6780000000000000000";

function page(options = {}) {
    const marked = [];
    function element(name) {
        return {style:{}, getClientRects:()=>[{}], scrollIntoView:()=>marked.push(name),
                closest() { return this; }, click() { throw Error("No simulated writes"); }};
    }
    const card = {querySelector:selector=>element(selector)};
    const row = element("comment");
    const doc = {
        querySelector(selector) {
            if (selector === '[data-more-menu-item-id="' + id + '"]' && !options.absent)
                return {closest:()=>card};
            if (selector === '[data-comment-id="' + cid + '"]' && !options.absent) return row;
            return null;
        },
        getElementById:()=>null,
        querySelectorAll:()=>[]
    };
    const world = {window:{}, document:doc, location:new URL("https://www.tiktok.com/@viewer/video/" + id)};
    vm.runInNewContext(script,world);
    return {guide:world.window.loopframeGuide, marked};
}

test("video guides target the exact visible native site buttons without writing", () => {
    const p = page();
    assert.equal(p.guide(id, "like"), true);
    assert.equal(p.guide(id, "bookmark"), true);
    assert.deepEqual(p.marked, ['[data-e2e="like-icon"]','[data-e2e="favorite-icon"]']);
});
test("no control is highlighted when the post identity or visible target is missing", () => {
    const p = page();
    assert.equal(p.guide("9999999999999999999", "like"), false);
    assert.equal(page({absent:true}).guide(id, "like"), false);
    assert.deepEqual(p.marked, []);
});
test("only the chosen comment is marked", () => {
    const p = page();
    assert.equal(p.guide(id, "comment", "bad"), false);
    assert.equal(p.guide(id, "comment", "6780000000000000001", "Someone", "Hi"), false);
    assert.equal(p.guide(id, "comment", cid, "Someone", "Hi"), true);
    assert.deepEqual(p.marked, ["comment"]);
});
