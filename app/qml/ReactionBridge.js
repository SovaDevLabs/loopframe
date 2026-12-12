/* Guide the viewer to a first-party control. All gestures go directly to TikTok. */
(function () {
    "use strict";
    const route = /^\/@[\w.-]{1,32}\/video\/(\d{10,22})\/?$/.exec(location.pathname);
    if (location.origin !== "https://www.tiktok.com" || !route) return;

    function videoControl(id, kind) {
        const marker = document.querySelector('[data-more-menu-item-id="' + id + '"]') ||
            document.querySelector('[id^="xgwrapper-"][id$="-' + id + '"]');
        const card = marker && marker.closest("article");
        const name = kind === "like" ? "like-icon" : "favorite-icon";
        const icon = card && card.querySelector('[data-e2e="' + name + '"]');
        return icon && (icon.closest('button,[role="button"]') || icon);
    }
    function commentControl(id, author, text) {
        const target = document.querySelector('[data-comment-id="' + id + '"]') ||
            document.getElementById("comment-" + id);
        if (target) return target;
        // Mark only an unambiguous exact match. The link still targets the comment
        // when TikTok uses another DOM layout or has not loaded this reply yet.
        const nodes = Array.from(document.querySelectorAll('[data-e2e^="comment-level-"]'));
        const matching = nodes.filter(node => {
            if (node.textContent.trim() !== text) return false;
            const container = node.parentElement && node.parentElement.parentElement;
            const name = container && container.querySelector('[data-e2e^="comment-username"]');
            return name && name.textContent.trim() === author;
        });
        return matching.length === 1 ? matching[0] : null;
    }
    window.loopframeGuide = function (id, kind, cid, author, text) {
        if (id !== route[1] || !location.pathname.endsWith(route[0]) ||
            !["like", "bookmark", "comment"].includes(kind)) return false;
        if (kind === "comment" && !/^\d{1,24}$/.test(cid)) return false;
        const target = kind === "comment" ? commentControl(cid, author, text) : videoControl(id, kind);
        if (!target || !target.getClientRects().length) return false;
        target.scrollIntoView({block:"nearest", inline:"nearest"});
        target.style.outline = "3px solid #8cc15e";
        target.style.outlineOffset = "2px";
        return true;
    };
})();
