"""Read the current TikTok account's video lists using its app-owned session."""
import re
import sqlite3

import tiktokfeed as feed


_ENDPOINTS = {
    "posts": "post",
    "likes": "favorite",
    "bookmarks": "user/collect",
}
_HANDLE = re.compile(r"[A-Za-z0-9._]{1,32}")


def _identity():
    try:
        feed._load_profile()
    except (sqlite3.Error, OSError):
        # The login profile may be open in Chromium. The request below still
        # has to identify the account on the server before reading its lists.
        pass
    data = feed._api("/passport/web/account/info/", {
        "aid": 1988, "app_name": "tiktok_web", "app_language": "ru",
    })
    account = data.get("data") or {}
    if (data.get("message") != "success" or not feed._identified(account)
            or not _HANDLE.fullmatch(str(account.get("username") or ""))
            or not account.get("sec_user_id")):
        raise feed.FeedError("Войдите в TikTok, чтобы открыть профиль.")
    return account


def decode_page(kind, handle, data):
    if kind not in _ENDPOINTS or not isinstance(data, dict):
        return {"error": "Не удалось прочитать список видео."}
    status = data.get("statusCode", data.get("status_code"))
    items = data.get("itemList", data.get("item_list"))
    more = data.get("hasMore", data.get("has_more"))
    if more is None and (items == [] or data.get("total") == 0):
        more = False
    if status not in (0, "0") or more not in (True, False, 0, 1, "0", "1"):
        return {"error": "TikTok не предоставил этот список."}
    # Empty lists may omit itemList while explicitly reporting hasMore=false.
    has_more = more in (True, 1, "1")
    if items is None and not has_more:
        items = []
    if not isinstance(items, list):
        return {"error": "TikTok прислал неполный список."}
    cursor = str(data.get("cursor", ""))
    if has_more and not re.fullmatch(r"[0-9]{1,30}", cursor):
        return {"error": "TikTok не прислал следующую страницу."}
    clips = []
    for item in items:
        try:
            clip = feed._clip(item)
        except (ValueError, TypeError):
            continue
        if clip and (kind != "posts" or clip["author"].lower() == "@" + handle.lower()):
            if kind == "likes":
                clip["digged"] = True
            elif kind == "bookmarks":
                clip["collected"] = True
            clips.append(clip)
    return {"handle": handle, "clips": clips, "hasMore": has_more, "cursor": cursor,
            "filtered": len(items) - len(clips)}


def page(kind, cursor="0", expected=""):
    if kind not in _ENDPOINTS or not re.fullmatch(r"[0-9]{1,30}", str(cursor)):
        return {"error": "Неизвестный список видео."}
    try:
        account = _identity()
    except (OSError, sqlite3.Error, ValueError, TypeError, feed.FeedError):
        return {"error": "Не удалось подтвердить аккаунт TikTok. Проверьте подключение и вход."}
    handle = account["username"]
    if expected and handle.lower() != expected.lower():
        return {"error": "Аккаунт изменился. Откройте профиль заново."}
    try:
        data = feed._api("/api/" + _ENDPOINTS[kind] + "/item_list/", {
            "aid": 1988, "device_platform": "web_pc", "secUid": account["sec_user_id"],
            "count": 15, "cursor": str(cursor),
        })
        result = decode_page(kind, handle, data)
        if not result.get("error"):
            return result
    except (OSError, ValueError, TypeError, feed.FeedError):
        pass
    # Some lists are delivered only to the official profile page.
    return {"handle": handle, "reader": True}
