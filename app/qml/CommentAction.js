/* Submit a single comment in the verified, first-party TikTok session. */
(function () {
    "use strict";
    const route = /^\/@[A-Za-z0-9._-]+\/video\/(\d{10,22})\/?$/.exec(location.pathname);
    if (location.origin !== "https://www.tiktok.com" || !route) return;
    const clipId = route[1];
    let account = "unchecked";
    let sent = false;
    let receipt = null;
    let context = null;

    // The form does not need a second decoder while the native player is paused.
    function blockMedia() {
        if (!document.head) return false;
        const meta = document.createElement("meta");
        meta.httpEquiv = "Content-Security-Policy";
        meta.content = "media-src 'none'";
        document.head.prepend(meta);
        return true;
    }
    if (!blockMedia()) {
        const observer = new MutationObserver(() => { if (blockMedia()) observer.disconnect(); });
        observer.observe(document, {childList:true, subtree:true});
    }

    function identified(user) {
        return user && (/^[1-9]\d{4,24}$/.test(String(user.uid || user.user_id_str || user.user_id || "")) ||
            String(user.secUid || user.sec_user_id || "").length > 12);
    }
    function checkAccount() {
        if (account !== "unchecked") return;
        account = "checking";
        fetch("/passport/web/account/info/?aid=1988&app_name=tiktok_web", {
            credentials:"same-origin", cache:"no-store"
        }).then(r => r.json()).then(data => {
            account = data.message === "success" && identified(data.data) ? "ok" : "guest";
        }).catch(() => {account = "unavailable";});
    }
    function readContext() {
        const script = document.getElementById("__UNIVERSAL_DATA_FOR_REHYDRATION__");
        if (!script) return;
        try {
            const scope = JSON.parse(script.textContent).__DEFAULT_SCOPE__;
            const info = scope["webapp.video-detail"];
            const item = info && info.itemInfo && info.itemInfo.itemStruct;
            const ctx = scope["webapp.app-context"];
            if (!item || String(item.id) !== clipId || !ctx || !ctx.csrfToken) return;
            context = {csrf:ctx.csrfToken, language:ctx.language || "ru", region:ctx.region || ""};
            if (identified(ctx.user)) account = "ok";
        } catch (_) {}
    }
    function acknowledge(data, text) {
        const code = data && (data.status_code === undefined ? data.statusCode : data.status_code);
        if (code === undefined || code === null) return {state:"unconfirmed"};
        if (String(code) !== "0") return {state:"rejected", code:String(code).replace(/[^0-9-]/g,"").slice(0,12)};
        const comment = data.comment;
        if (!comment || String(comment.text || "").trim() !== text ||
            (comment.aweme_id && String(comment.aweme_id) !== clipId) ||
            !/^\d{1,24}$/.test(String(comment.cid || ""))) return {state:"unconfirmed"};
        const user = comment.user || {};
        return {state:"published",row:{id:String(comment.cid),text:comment.text,
                author:String(user.nickname || user.unique_id || "Вы"),replies:0}};
    }
    function step(id, draft, submit) {
        if (receipt) return receipt;
        if (sent) return {state:"sent"};
        if (String(id) !== clipId || location.pathname.replace(/\/$/,"") !== route[0].replace(/\/$/,""))
            return {state:"wrong"};
        if (document.readyState !== "complete") return {state:"loading"};
        if (!context) readContext();
        if (!context) return {state:"loading"};
        checkAccount();
        if (account === "guest" || account === "unavailable") return {state:"session"};
        if (account !== "ok") return {state:"loading"};
        if (!submit) return {state:"ready"};
        const text = String(draft || "").trim();
        if (!text) return {state:"empty"};
        const url = new URL("/api/comment/publish/", location.origin);
        const params = {aid:"1988", app_name:"tiktok_web", app_language:context.language, channel:"tiktok_web",
                        device_platform:"web_pc", from_page:"video", region:context.region,
                        aweme_id:clipId, text:text, text_extra:"[]"};
        Object.keys(params).forEach(key => url.searchParams.set(key, params[key]));
        sent = true;
        fetch(url.toString(), {method:"POST", credentials:"same-origin", redirect:"error", cache:"no-store",
            headers:{"tt-csrf-token":context.csrf,"Content-Type":"application/x-www-form-urlencoded"},
            body:""
        }).then(r => r.json()).then(data => {receipt = acknowledge(data,text);})
          .catch(() => {receipt = {state:"unconfirmed"};});
        return {state:"sent"};
    }
    window.loopframeCommentStep = step;
})();
