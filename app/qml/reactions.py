"""Change one reaction through the signed-in Loopframe session and verify its state."""
import http.client
import json
import re
import sqlite3
import urllib.error
import urllib.parse
import urllib.request

import profilevideos
import tiktokcomments
import tiktokfeed as feed


_NETWORK_ERRORS = (ValueError, KeyError, TypeError, OSError, sqlite3.Error,
                   http.client.HTTPException, feed.FeedError)
_POST_URL = re.compile(r"https://www\.tiktok\.com/@[\w.-]{1,32}/video/([0-9]{10,22})/?", re.ASCII)


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def _detail(url, clip_id):
    scope = feed._page(url)
    context = scope.get("webapp.app-context") or {}
    item = ((scope.get("webapp.video-detail") or {}).get("itemInfo") or {}).get("itemStruct") or {}
    if str(item.get("id")) != clip_id:
        raise ValueError("Unexpected video")
    return context, item


def _post(url, clip_id, kind, desired, comment_id, context, item):
    paths = {"like": "/api/commit/item/digg/", "bookmark": "/api/item/collect/", "comment": "/api/comment/digg/"}
    params = {"aid": "1988", "app_name": "tiktok_web", "device_platform": "web_pc", "from_page": "video"}
    if kind == "like":
        params.update(aweme_id=clip_id, type=1 if desired else 0, channel_id=0)
    elif kind == "bookmark":
        params.update(itemId=clip_id, action=1 if desired else 2, secUid=(item.get("author") or {}).get("secUid", ""))
    else:
        params.update(aweme_id=clip_id, cid=comment_id, digg_type=1 if desired else 2, channel_id=0)
    req = urllib.request.Request(feed.ORIGIN + paths[kind] + "?" + urllib.parse.urlencode(params),
                                 method="POST", data=b"", headers={
                                     "Origin": feed.ORIGIN, "Referer": url, "User-Agent": feed.USER_AGENT,
                                     "Accept": "application/json", "tt-csrf-token": context["csrfToken"],
                                     "Content-Type": "application/x-www-form-urlencoded",
                                 })
    opener = urllib.request.build_opener(_NoRedirect(), urllib.request.HTTPCookieProcessor(feed._jar))
    with opener.open(req, timeout=9) as response:
        payload = json.loads(response.read(256 * 1024))
    return payload.get("status_code", payload.get("statusCode")) if isinstance(payload, dict) else None


def _comment_state(clip_id, comment_id, cursor, parent):
    for row in tiktokcomments.page(clip_id, cursor, parent).get("rows", []):
        if row["id"] == comment_id:
            return {"value": row["liked"], "likes": row["likes"]}
    return {}


def _membership(clip_id, kind):
    result = profilevideos.page("likes" if kind == "like" else "bookmarks")
    if "clips" not in result:
        return None
    if any(clip["id"] == clip_id for clip in result["clips"]):
        return True
    # Absence on a partial or filtered page says nothing about an older entry.
    if result.get("hasMore") is False and result.get("filtered") == 0:
        return False
    return None


def _readback(url, clip_id, kind, comment_id, cursor, parent):
    if kind == "comment":
        if feed._session_confirmed("ru"):
            return _comment_state(clip_id, comment_id, cursor, parent)
        return {}
    # A cached page flag may lag behind a successful membership change. A positive
    # account list entry, or a complete list without it, is direct evidence.
    listed = _membership(clip_id, kind)
    if listed is not None:
        return {"value": listed}
    context, item = _detail(url, clip_id)
    if feed._identified(context.get("user")):
        return {"value": tiktokcomments._flag(item.get("digged" if kind == "like" else "collected"))}
    return {}


def set_reaction(clip_id, url, kind, desired, comment_id="", cursor="0", parent=""):
    match = _POST_URL.fullmatch(url) if isinstance(url, str) else None
    if (not match or match[1] != clip_id or kind not in ("like", "bookmark", "comment")
            or not isinstance(desired, bool)):
        return {"message": "Не удалось определить действие или ролик."}
    if kind == "comment" and (not re.fullmatch(r"[0-9]{1,24}", comment_id)
                              or not re.fullmatch(r"[0-9]{1,24}", cursor)
                              or parent and not re.fullmatch(r"[0-9]{1,24}", parent)):
        return {"message": "Не удалось определить комментарий."}
    try:
        feed._load_profile()
        context, item = _detail(url, clip_id)
        if not feed._identified(context.get("user")) and not feed._session_confirmed("ru"):
            return {"message": "Войдите в TikTok ещё раз."}
        if not isinstance(context.get("csrfToken"), str) or not context["csrfToken"]:
            return {"message": "TikTok не предоставил данные для сохранения реакции."}
        if kind == "comment" and not _comment_state(clip_id, comment_id, cursor, parent):
            return {"message": "Обновите список комментариев и повторите действие."}
    except _NETWORK_ERRORS:
        return {"message": "Не удалось проверить сеанс TikTok или открыть выбранный ролик."}

    # There is exactly one POST, even if the response is empty or times out.
    code = None
    failure = ""
    try:
        code = _post(url, clip_id, kind, desired, comment_id, context, item)
    except urllib.error.HTTPError as error:
        failure = "TikTok отклонил действие (HTTP %d)." % error.code
    except _NETWORK_ERRORS:
        pass
    if code is not None and str(code) != "0":
        failure = "TikTok отклонил изменение реакции."
    try:
        state = _readback(url, clip_id, kind, comment_id, cursor, parent)
    except _NETWORK_ERRORS:
        state = {}
    if state.get("value") is desired and not failure:
        if kind == "bookmark":
            message = "Ролик в закладках TikTok." if desired else "Закладка удалена."
        else:
            message = "Лайк поставлен." if desired else "Лайк снят."
        return dict(state, confirmed=True, message=message)
    if not failure:
        failure = ("TikTok не сохранил изменение реакции." if isinstance(state.get("value"), bool)
                   else "Не удалось подтвердить реакцию в TikTok.")
    return dict(state, confirmed=False, message=failure)
