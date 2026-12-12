/* Validate the actual request and receipt in an isolated first-party page mock. */
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const action = fs.readFileSync(path.join(__dirname, "../app/qml/CommentAction.js"), "utf8");
const id = "6718335390845095173";
const settle = () => new Promise(resolve=>setImmediate(resolve));

function page(loggedIn=true) {
    const calls = [];
    let respond;
    function fetch(url,options) {
        if (String(url).startsWith("/passport/")) {
            return Promise.resolve({json:() => Promise.resolve(loggedIn ?
                {message:"success", data:{user_id_str:"1234567"}} : {message:"error", data:{}})});
        }
        calls.push({url:new URL(url), options});
        return new Promise(resolve=>{respond = data => resolve({json:()=> Promise.resolve(data)});});
    }
    const scope = {"webapp.video-detail":{itemInfo:{itemStruct:{id}}},
                   "webapp.app-context":{csrfToken:"unit-test-csrf",language:"ru"}};
    const document = {head:{prepend(){}}, createElement:()=>({}), readyState:"complete",
        getElementById:()=>({textContent:JSON.stringify({__DEFAULT_SCOPE__:scope})})};
    const window = {};
    vm.runInNewContext(action,{document,window,location:new URL("https://www.tiktok.com/@scout2015/video/"+id),fetch,URL});
    return {calls, step:(text,send,item=id)=>window.loopframeCommentStep(item,text,send),
        finish:async data=>{respond(data);await settle();}};
}
(async () => {
    const msg="Привет & «мир»";
    const a=page(), b=page(false);
    assert.equal(a.step(msg,false).state,"loading");
    b.step(msg,true); await settle();
    assert.equal(a.step(msg,false).state,"ready"); assert.equal(a.calls.length,0);
    assert.equal(b.step(msg,true).state,"session"); assert.equal(b.calls.length,0);
    assert.equal(a.step(msg,true,"88888888888").state,"wrong"); assert.equal(a.calls.length,0);
    assert.equal(a.step(msg,true).state,"sent"); assert.equal(a.step(msg,true).state,"sent");
    assert.equal(a.calls.length,1);
    const {url,options}=a.calls[0];
    assert.equal(url.origin,"https://www.tiktok.com");assert.equal(url.pathname,"/api/comment/publish/");
    assert.equal(url.searchParams.get("aweme_id"),id);assert.equal(url.searchParams.get("text"),msg);
    assert.equal(url.searchParams.get("text_extra"),"[]");assert.equal(options.method,"POST");
    assert.equal(options.headers["tt-csrf-token"],"unit-test-csrf");assert.equal(options.credentials,"same-origin");
    await a.finish({status_code:0,comment:{text:msg,cid:"9720000000000000001",aweme_id:id,user:{nickname:"Тест"}}});
    assert.equal(a.step(msg,true).row.id,"9720000000000000001");
    assert.equal(a.step(msg,true).state,"published");
    for(const [response,expected] of [[{status_code:8},"rejected"],[{status_code:0,comment:{text:msg,cid:"12",aweme_id:"99999999999"}},"unconfirmed"]]) {
        const c=page(); c.step(msg,false); await settle(); c.step(msg,true); await c.finish(response);
        assert.equal(c.step(msg,true).state,expected); assert.equal(c.calls.length,1);
    }
    console.log("Comment request, verified session, receipt, duplicate-click and rejection checks passed.");
})().catch(err=>{console.error(err); process.exitCode=1;});
