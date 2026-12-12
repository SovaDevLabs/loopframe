/* Listen for the video list requested by the currently open TikTok profile. */
(function () {
    "use strict";
    const route = /^\/@([A-Za-z0-9._]{1,32})\/?$/.exec(location.pathname);
    if (location.origin !== "https://www.tiktok.com" || !route) return;
    const paths = {"/api/post/item_list/": "posts", "/api/favorite/item_list/": "likes",
                   "/api/user/collect/item_list/": "bookmarks"};
    const pages = {posts: [], likes: [], bookmarks: []};
    const selectors = {posts: '[data-e2e="videos-tab"]', likes: '[data-e2e="liked-tab"]',
                       bookmarks: '[data-e2e="favorites-tab"],[data-e2e="favorite-tab"]'};
    let selected = "", previousScroll = 0;
    function kindOf(url) {
        try {
            const address = new URL(url, location.href);
            return address.origin === location.origin && paths[address.pathname];
        } catch (_) { return ""; }
    }
    function collect(kind, data) {
        if (!data || typeof data !== "object") return;
        const items = data.itemList || data.item_list || [];
        if (!Array.isArray(items)) return;
        const row = {statusCode: data.statusCode === undefined ? data.status_code : data.statusCode,
                     cursor: String(data.cursor === undefined ? "" : data.cursor),
                     hasMore: data.hasMore === undefined ? data.has_more : data.hasMore,
                     itemList: items.filter(item => item && item.video && item.author && !item.imagePost)
                     .map(item => ({id: String(item.id), author:{uniqueId:item.author.uniqueId}, desc:item.desc,
                          digged:item.digged, collected:item.collected,
                          video:{cover:item.video.cover, duration:item.video.duration,
                                 playAddr:item.video.playAddr, downloadAddr:item.video.downloadAddr,
                                 width:item.video.width, height:item.video.height, codecType:item.video.codecType,
                                 bitrate:item.video.bitrate, PlayAddrStruct:item.video.PlayAddrStruct, bitrateInfo:item.video.bitrateInfo || []}}))};
        if (pages[kind].length < 8) pages[kind].push(row);
    }
    const originalFetch = window.fetch;
    window.fetch = function () {
        const response = originalFetch.apply(this, arguments);
        const input = arguments[0], k = kindOf(typeof input === "string" ? input : input && input.url);
        if(k) response.then(r=>r.clone().json()).then(data=>collect(k,data)).catch(()=>{});
        return response;
    };
    const open = XMLHttpRequest.prototype.open;
    XMLHttpRequest.prototype.open = function(method,url) {
        const k = kindOf(url);
        if(k) this.addEventListener("load",function() {
            try { collect(k, this.responseType === "json" ? this.response : JSON.parse(this.responseText)); }
            catch(_){}
        },{once:true});
        return open.apply(this, arguments);
    };
    function disableMedia() {
        if (!document.head) return false;
        const meta = document.createElement("meta");
        meta.httpEquiv = "Content-Security-Policy"; meta.content = "media-src 'none'";
        document.head.prepend(meta);
        return true;
    }
    if (!disableMedia()) {
        const observer = new MutationObserver(()=>{if(disableMedia()) observer.disconnect();});
        observer.observe(document,{subtree:true,childList:true});
    }
    window.loopframeProfilePage = function(kind, handle, advance) {
        if (!pages[kind] || route[1].toLowerCase() !== handle.toLowerCase()) return null;
        if (pages[kind].length) return pages[kind].shift();
        if (selected !== kind) {
            if (kind !== "posts") {
                const tab = document.querySelector(selectors[kind]);
                if (!tab) return null;
                tab.click();
            }
            selected = kind;
        }
        if (advance && Date.now() - previousScroll >= 1200) {
            const elements = document.querySelectorAll('[data-e2e="user-post-item"] a, [data-e2e="user-liked-item"] a, main a[href*="/video/"]');
            if (elements.length) {
                elements[elements.length-1].scrollIntoView({block:"end",behavior:"auto"});
                previousScroll = Date.now();
            }
        }
        return null;
    };
})();
