/* ApplicationWorld. Expose only the server's signed-in/guest status to Qt. */
(function () {
    if (location.origin !== "https://www.tiktok.com") return;
    let pending = false;
    let checked = 0;
    let status = "waiting";
    window.loopframeAccountState = function () {
        if (!pending && Date.now() - checked > 4500 && status !== "confirmed") {
            pending = true;
            checked = Date.now();
            fetch("/passport/web/account/info/?aid=1988&app_name=tiktok_web&app_language=ru", {
                credentials: "same-origin", cache: "no-store"
            }).then(response => response.json()).then(data => {
                const user = data.data || {};
                if (data.message === "success" && (
                    /^[1-9]\d{4,24}$/.test(String(user.user_id_str || user.user_id || "")) ||
                    (typeof user.sec_user_id === "string" && user.sec_user_id.length > 12))) {
                    status = "confirmed";
                } else {
                    status = "guest";
                }
            }).catch(() => { status = "unavailable"; }).then(() => { pending = false; });
        }
        return status;
    };
})();
