/* Runs offline. All buttons and responses live inside the isolated fixture. */
const {test} = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const script = fs.readFileSync(path.join(__dirname, "../app/qml/ReactionBridge.js"), "utf8");
const id = "6718335390845095173";
function viewer(kind, current, options = {}) {
    let count = 0;
    let clock = 0;
    let sent = 0;
    let displayed = current;
    const url = "https://www.tiktok.com/@viewer/video/" + id;
    class XHR {
        open() {}
        addEventListener(event, fn) { if (event === "load") this.listener = fn; }
        abort() {}
        send() {
            ++sent;
            this.status = options.status || 200;
            this.responseType = "json";
            this.response = options.unknownReceipt ? {} : {status_code: options.code || 0};
            if (this.listener) this.listener();
        }
    }
    const card = {};
    const button = {
        closest(selector) { return selector === "article" ? card : this; },
        getAttribute(attr) {
            if (kind === "like" && attr === "aria-pressed") return String(displayed);
            if (kind === "bookmark" && attr === "aria-label") return displayed ? "Remove from Favorites" : "Add to Favorites.";
            return null;
        },
        click() {
            ++count;
            const xhr = new world.XMLHttpRequest();
            const route = kind === "like" ? "/api/commit/item/digg/?aweme_id=" : "/api/item/collect/?itemId=";
            const direction = options.wrongDirection ? "7" : (!current ? "1" : (kind === "like" ? "0" : "2"));
            xhr.open("POST", route + (options.receiptId || id) + (kind === "like" ? "&type=" : "&action=") + direction);
            xhr.send(null);
        }
    };
    if (options.bound) button.__reactFiber$fixture = {
        memoizedProps:{itemId:options.bound}, return:{stateNode:card}
    };
    const scope = {};
    scope["webapp.app-context"] = {user:{uid:"1234567"}};
    scope["webapp.video-detail"] = {itemInfo:{itemStruct:{id:id,digged:options.fresh,collected:options.fresh}}};
    const parsed = {querySelector:()=>({textContent:JSON.stringify({__DEFAULT_SCOPE__:scope})})};
    const world = {
        location:new URL(url), URL, URLSearchParams, WeakMap, XMLHttpRequest:XHR,
        Date:{now(){return clock;}},
        DOMParser:class { parseFromString(){return parsed;} },
        document:{
            head:{prepend(){}}, createElement:()=>({}),
            querySelector(selector) {
                if (!options.noMarker && selector === '[data-more-menu-item-id="' + id + '"]')
                    return {closest:()=>({querySelector:()=>button})};
                return null;
            },
            querySelectorAll:()=>[button]
        },
        fetch: async ()=>({ok:true,text:async()=>"<html/>"})
    };
    world.window = world;
    vm.runInNewContext(script,world);
    return {bridge:world.loopframeReactions,clicks:()=>count,sent:()=>sent,display:(v)=>{displayed=v;},advance:(ms)=>{clock+=ms;}};
}

test("A neutral add button preserves an already-applied account reaction", () => {
    for (const kind of ["like","bookmark"]) {
        const f = viewer(kind,true);
        assert.equal(f.bridge.start(id,kind,true).phase,"done");
        assert.equal(f.clicks(),0);
    }
});
test("A single user request changes only the chosen clip and awaits a matching receipt", () => {
    for (const kind of ["like","bookmark"]) {
        for (const before of [false,true]) {
            const f = viewer(kind,before);
            assert.equal(f.bridge.start("7999999999999999999",kind,!before).phase,"invalid");
            assert.equal(f.clicks(),0);
            assert.equal(f.bridge.start(id,kind,!before).phase,"done");
            assert.equal(f.bridge.start(id,kind,!before).phase,"done");
            assert.equal(f.clicks(),1);
        }
    }
});
test("A server refusal never changes the confirmed state", () => {
    const f=viewer("like",false,{code:8});
    assert.equal(f.bridge.start(id,"like",true).phase,"rejected");
    assert.equal(f.clicks(),1);
});
test("An outbound request for another post or direction is never sent", () => {
    for (const options of [{receiptId:"7999999999999999999"},{wrongDirection:true}]) {
        const f=viewer("bookmark",false,options);
        assert.equal(f.bridge.start(id,"bookmark",true).phase,"rejected");
        assert.equal(f.sent(),0);
    }
});
test("An account-bound re-read confirms a write when the receipt format is unavailable", async () => {
    const g=viewer("bookmark",false,{unknownReceipt:true,fresh:true});
    assert.equal(g.bridge.start(id,"bookmark",true).phase,"sent");
    g.advance(4000);
    g.bridge.poll();
    await new Promise(resolve=>setImmediate(resolve));
    assert.equal(g.bridge.poll().phase,"done");
    assert.equal(g.clicks(),1);
});

test("A same-author card for another clip cannot receive an action", () => {
    const wrong = viewer("like",false,{noMarker:true,bound:"7999999999999999999"});
    assert.equal(wrong.bridge.start(id,"like",true).phase,"loading");
    assert.equal(wrong.clicks(),0);
    const unknown = viewer("bookmark",false,{noMarker:true});
    assert.equal(unknown.bridge.start(id,"bookmark",true).phase,"loading");
    assert.equal(unknown.clicks(),0);
    const exact = viewer("bookmark",false,{noMarker:true,bound:id});
    assert.equal(exact.bridge.start(id,"bookmark",true).phase,"done");
    assert.equal(exact.clicks(),1);
});

test("TikTok rolling back an optimistic like is reported immediately", () => {
    const f=viewer("like",false,{unknownReceipt:true,fresh:false});
    assert.equal(f.bridge.start(id,"like",true).phase,"sent");
    f.display(true);
    assert.equal(f.bridge.poll().phase,"sent");
    f.display(false);
    assert.equal(f.bridge.poll().phase,"reverted");
    assert.equal(f.sent(),1);
});
