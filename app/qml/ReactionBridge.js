/* The native buttons use TikTok's own controls on the selected post. */
(function () {
    "use strict";
    if (location.origin !== "https://www.tiktok.com" || !/^\/@[^/]+\/video\/\d+\/?$/.test(location.pathname)) return;

    const paths = {like: "/api/commit/item/digg", bookmark: "/api/item/collect"};
    const markers = {like: "like-icon", bookmark: "favorite-icon"};
    let action;

    function disableMedia() {
        if (!document.head) return false;
        const policy = document.createElement("meta");
        policy.httpEquiv = "Content-Security-Policy";
        policy.content = "media-src 'none'";
        document.head.prepend(policy);
        return true;
    }
    if (!disableMedia()) {
        const observer = new MutationObserver(function () {
            if (disableMedia()) observer.disconnect();
        });
        observer.observe(document, {childList: true, subtree: true});
    }

    function postData(doc, id, requireAccount) {
        try {
            const scope = JSON.parse(doc.querySelector("#__UNIVERSAL_DATA_FOR_REHYDRATION__").textContent).__DEFAULT_SCOPE__;
            const user = scope["webapp.app-context"].user || {};
            const item = scope["webapp.video-detail"].itemInfo.itemStruct;
            const identified = /^[1-9]\d{4,24}$/.test(String(user.uid || "")) ||
                typeof user.secUid === "string" && user.secUid.length > 12;
            if (String(item.id) === id && (!requireAccount || identified)) return item;
        } catch (_) {}
        return null;
    }
    function boundId(control) {
        // With media disabled, the site sometimes unmounts the video wrapper.
        // Its rendered action component still receives the exact itemId it acts
        // on. Stop at this card; an adjacent or outer card must never match.
        const card = control.closest("article");
        if (!card) return "";
        const key = Object.keys(control).find(key=>key.startsWith("__reactFiber$"));
        for (let node = key && control[key], depth = 0;
             node && node.stateNode !== card && depth < 32; node = node.return, ++depth) {
            const props = node.memoizedProps;
            if (!props) continue;
            const candidate = props.itemId || (props.item && props.item.id);
            if (typeof candidate === "string" && /^\d{10,22}$/.test(candidate)) return candidate;
        }
        return "";
    }
    function controlFor(id, kind) {
        const selector = '[data-e2e="' + markers[kind] + '"]';
        const marker = document.querySelector('[data-more-menu-item-id="' + id + '"]') ||
            document.querySelector('[id^="xgwrapper-"][id$="-' + id + '"]');
        const article = marker && marker.closest("article");
        if (article) {
            const el = article.querySelector(selector);
            const button = el && el.closest('button,[role="button"]');
            if (button) {
                const bound = boundId(button);
                if (!bound || bound === id) return button;
            }
        }
        for (const el of document.querySelectorAll("article " + selector)) {
            const button = el.closest('button,[role="button"]');
            if (button && boundId(button) === id) return button;
        }
        return null;
    }
    function stateOf(button, id, kind) {
        const pressed = button.getAttribute("aria-pressed");
        if (pressed === "true" || pressed === "false") return pressed === "true";
        const label = (button.getAttribute("aria-label") || "").trim();
        if (kind === "bookmark") {
            if (/^(remove from favou?rites|remove from bookmarks|убрать из (избранного|закладок)|удалить из (избранного|закладок))/i.test(label)) return true;
            if (/^(add to favou?rites|add to bookmarks|добавить в (избранное|закладки))/i.test(label)) return false;
        }
        const item = postData(document,id,true);
        const value = item && item[kind === "like" ? "digged" : "collected"];
        return typeof value === "boolean" ? value : null;
    }
    function inspect(id, kind) {
        if (!Object.prototype.hasOwnProperty.call(paths,kind) || !/^\d{10,22}$/.test(id) ||
                !location.pathname.endsWith("/video/" + id) && !location.pathname.endsWith("/video/" + id + "/"))
            return {phase: "invalid"};
        const control = controlFor(id, kind);
        if (!control) return {phase: "loading"};
        if (control.disabled || control.getAttribute("aria-disabled") === "true") return {phase:"disabled"};
        const value = stateOf(control,id,kind);
        return typeof value === "boolean" ? {phase:"ready",value:value} : {phase:"unknown"};
    }

    // Only receipts for the active post and action are relevant. The page makes
    // and authenticates its request; no session keys or request URLs leave it.
    function matchingRequest(url, method, body) {
        if (!action) return null;
        let address;
        try { address = new URL(url, location.href); } catch (_) { return null; }
        if (address.protocol !== "https:" || !/(^|\.)tiktok\.com$/.test(address.hostname)) return null;
        const path = address.pathname.replace(/\/$/,"");
        if (path !== paths.like && path !== paths.bookmark) return null;
        if (action.phase !== "sent") return false;
        let fields = body;
        if (typeof fields === "string") {
            if (/^\s*\{/.test(fields)) {
                try { fields = JSON.parse(fields); } catch (_) { fields = null; }
            } else fields = new URLSearchParams(fields);
        }
        function param(key) {
            const value = fields && (typeof fields.get === "function" ? fields.get(key) : fields[key]);
            return address.searchParams.get(key) || (value == null ? "" : String(value));
        }
        const like = action.kind === "like";
        const direction = action.desired ? "1" : (like ? "0" : "2");
        if (String(method).toUpperCase() !== "POST" || path !== paths[action.kind] ||
                param(like ? "aweme_id" : "itemId") !== action.id ||
                param(like ? "type" : "action") !== direction) {
            // The component may have re-rendered between the read and command.
            // A write for another clip or the opposite direction must not leave the page.
            action.phase = "rejected";
            return false;
        }
        action.issued = true;
        return action;
    }
    function receipt(ticket, status, data) {
        if (!ticket || ticket !== action || ticket.phase !== "sent") return;
        ticket.transportFinished = true;
        const code = data && (data.status_code !== undefined ? data.status_code : data.statusCode);
        if (status >= 200 && status < 300 && (code === 0 || code === "0")) ticket.phase = "done";
        else if (status >= 400 || code !== undefined && code !== null) ticket.phase = "rejected";
    }
    const originalFetch = window.fetch;
    window.fetch = function (input, init) {
        const url = typeof input === "string" ? input : input && (input.url || input.href);
        const method = init && init.method || input && input.method || "GET";
        const ticket = matchingRequest(url, method, init && init.body);
        if (ticket === false) return Promise.reject(new Error("Reaction target changed"));
        const result = originalFetch.apply(this, arguments);
        if (ticket) result.then(function (r) {
            r.clone().json().then(d=>receipt(ticket,r.status,d),()=>receipt(ticket,r.status,null));
        },()=>receipt(ticket,0,null));
        return result;
    };
    const open = XMLHttpRequest.prototype.open;
    const send = XMLHttpRequest.prototype.send;
    const requests = new WeakMap();
    XMLHttpRequest.prototype.open = function (method, url) {
        requests.set(this, {method:method,url:url});
        return open.apply(this, arguments);
    };
    XMLHttpRequest.prototype.send = function (body) {
        const req = requests.get(this);
        const ticket = req && matchingRequest(req.url,req.method,body);
        if (ticket === false) { this.abort(); return; }
        if (ticket) {
            this.addEventListener("load", function () {
                let data;
                try { data = this.responseType === "json" ? this.response : JSON.parse(this.responseText); }
                catch (_) {}
                receipt(ticket,this.status,data);
            }, {once:true});
            this.addEventListener("error", ()=>receipt(ticket,0,null), {once:true});
        }
        return send.apply(this,arguments);
    };
    function start(id, kind, desired) {
        if (action) return {phase:action.phase};
        const before = inspect(id,kind);
        if (before.phase !== "ready") return before;
        if (before.value === desired) return {phase:"done"};
        const button = controlFor(id,kind);
        if (!button) return {phase:"loading"};
        action = {id:id,kind:kind,desired:desired,phase:"sent",since:Date.now(),checked:false};
        button.click();
        return {phase:action.phase};
    }
    function poll() {
        const current = action;
        if (!current) return {phase:"invalid"};
        if (current.phase === "sent") {
            const observed = inspect(current.id,current.kind);
            if (observed.phase === "ready") {
                if (observed.value === current.desired) current.showedDesired = true;
                else if (current.issued && current.showedDesired) current.phase = "reverted";
            }
        }
        // Some client versions pass an opaque Request object to fetch. Confirm
        // via a fresh account-bound copy of the exact post if the receipt was
        // unavailable. Optimistic changes to the button alone are insufficient.
        if (current.phase === "sent" && !current.checked && Date.now() - current.since > 3500) {
            current.checked = true;
            originalFetch.call(window,location.href,{cache:"no-store",credentials:"same-origin"})
                .then(r=>r.ok ? r.text() : "")
                .then(html=>{
                    const item = postData(new DOMParser().parseFromString(html,"text/html"),current.id,true);
                    const value = item && item[current.kind === "like" ? "digged" : "collected"];
                    if (current.phase !== "sent" || typeof value !== "boolean") return;
                    if (value === current.desired) current.phase = "done";
                    else if (current.transportFinished) current.phase = "unchanged";
                }).catch(function () {});
        }
        return {phase:current.phase};
    }
    window.loopframeReactions = {inspect:inspect,start:start,poll:poll};
})();
