/* Capture only ordinary recommendation lists that TikTok delivers to its own page. */
(function () {
    "use strict";
    if (location.origin !== "https://www.tiktok.com" || !/^\/(?:foryou\/?)?$/.test(location.pathname))
        return;
    function disablePageMedia() {
        if (!document.head) return false;
        const policy = document.createElement("meta");
        policy.httpEquiv = "Content-Security-Policy";
        policy.content = "media-src 'none'";
        document.head.prepend(policy);
        return true;
    }
    if (!disablePageMedia()) {
        const observer = new MutationObserver(function () {
            if (disablePageMedia()) observer.disconnect();
        });
        observer.observe(document, {childList: true, subtree: true});
    }
    let items = [];
    function recommend(url) {
        try {
            const parsed = new URL(url, location.href);
            return parsed.origin === location.origin && parsed.pathname === "/api/recommend/item_list/";
        } catch (_) {
            return false;
        }
    }
    function observe(data) {
        const rows = data && (data.itemList || data.item_list);
        if (!Array.isArray(rows)) return;
        items = items.concat(rows.filter(row => row && row.video && row.author && !row.imagePost).slice(0, 20).map(row => {
            const v = row.video;
            return {id: String(row.id), desc: String(row.desc || ""), digged: row.digged, collected: row.collected, author: {uniqueId: row.author.uniqueId},
                    video: {cover: v.cover, duration: v.duration, playAddr: v.playAddr, downloadAddr: v.downloadAddr,
                            width:v.width, height:v.height, codecType:v.codecType, bitrate:v.bitrate,
                            PlayAddrStruct:v.PlayAddrStruct, bitrateInfo:v.bitrateInfo || []}};
        })).slice(-40);
    }
    const originalFetch = window.fetch;
    window.fetch = function () {
        const response = originalFetch.apply(this, arguments);
        const input = arguments[0];
        if (recommend(typeof input === "string" ? input : input && input.url)) {
            response.then(r => r.clone().json()).then(observe).catch(() => {});
        }
        return response;
    };
    const open = XMLHttpRequest.prototype.open;
    XMLHttpRequest.prototype.open = function (method, url) {
        if (recommend(url)) {
            this.addEventListener("load", function () {
                try { observe(this.responseType === "json" ? this.response : JSON.parse(this.responseText)); }
                catch (_) {}
            }, {once: true});
        }
        return open.apply(this, arguments);
    };
    // The site requests more data only when its feed reaches the visible end.
    // Advance the metadata reader on demand, leaving all playback to Qt.
    window.loopframeRecommended = function (advance) {
        if (items.length) {
            const result = items;
            items = [];
            return result;
        }
        if (advance) {
            const articles = document.querySelectorAll("article");
            const last = articles[articles.length - 1];
            if (last) {
                // Next can remain enabled while a muted, non-playing article is
                // still selected. Reaching the final article drives pagination.
                last.scrollIntoView({block: "start", behavior: "auto"});
            } else {
                const next = document.querySelector('button[data-e2e="feed-navigation-next"]');
                if (next && !next.disabled && next.getAttribute("aria-disabled") !== "true")
                    next.click();
            }
        }
        return [];
    };
})();
