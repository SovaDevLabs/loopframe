"""Read the comment threads served by TikTok for the selected video."""
import re

import tiktokfeed


def _text(row):
    if row.get("text"):
        return str(row["text"])
    if row.get("image_list") or row.get("imageList"):
        return "[Фото]"
    if row.get("sticker") or row.get("sticker_info"):
        return "[Стикер]"
    return ""


def _flag(value):
    if value in (1, "1", True):
        return True
    if value in (0, "0", False):
        return False
    return None


def _row(comment, clip_id):
    if not isinstance(comment, dict):
        return None
    cid = str(comment.get("cid") or "")
    text = _text(comment)
    if not cid.isdecimal() or not text:
        return None
    if comment.get("aweme_id") and str(comment["aweme_id"]) != clip_id:
        return None
    user = comment.get("user") or {}
    return {"id": cid, "text": text, "author": str(user.get("nickname") or user.get("unique_id") or "TikTok"),
            "replies": int(comment.get("reply_comment_total") or 0),
            "likes": int(comment["digg_count"]) if str(comment.get("digg_count", "")).isdigit() else None,
            "liked": _flag(comment.get("user_digged"))}


def page(clip_id, cursor="0", parent=""):
    if not re.fullmatch(r"[0-9]{10,22}", clip_id) or not re.fullmatch(r"[0-9]{1,24}", cursor):
        return {"error": "Не удалось определить ролик."}
    if parent and not re.fullmatch(r"[0-9]{1,24}", parent):
        return {"error": "Не удалось определить комментарий."}
    path = "/api/comment/list/"
    params = {"aid": 1988, "aweme_id": clip_id, "cursor": cursor, "count": 20}
    if parent:
        path = "/api/comment/list/reply/"
        params.update(item_id=clip_id, comment_id=parent)
    try:
        result = tiktokfeed._api(path, params)
        if str(result.get("status_code")) != "0" or "comments" not in result:
            return {"error": "TikTok не предоставил комментарии к этому ролику."}
        comments = result["comments"] or []
        if not isinstance(comments, list):
            return {"error": "Не удалось прочитать ответ TikTok."}
        rows = [row for entry in comments if (row := _row(entry, clip_id))]
        for row in rows:
            row.update(cursor=cursor, parentId=parent)
        next_cursor = str(result.get("cursor") or "0")
        more = str(result.get("has_more")) in ("1", "True") and next_cursor != cursor and next_cursor.isdecimal()
        return {"rows": rows, "cursor": next_cursor, "more": more, "error": ""}
    except (OSError, ValueError, TypeError, tiktokfeed.FeedError):
        return {"error": "Не удалось загрузить комментарии. Проверьте подключение."}


def reaction_state(clip_id, url, kind, comment_id="", cursor="0", parent=""):
    """Read the selected post or comment from TikTok after the user leaves its page."""
    match = re.fullmatch(r"https://www\.tiktok\.com/@[\w.-]{1,32}/video/([0-9]{10,22})/?", url, re.ASCII)
    if not match or match[1] != clip_id or kind not in ("like", "bookmark", "comment"):
        return {}
    try:
        if kind == "comment":
            if not re.fullmatch(r"[0-9]{1,24}", comment_id) or not tiktokfeed._session_confirmed("ru"):
                return {}
            result = page(clip_id, cursor, parent)
            for row in result.get("rows", []):
                if row["id"] == comment_id:
                    return {"value": row["liked"], "likes": row["likes"]}
            return {}
        scope = tiktokfeed._page(url)
        account = (scope.get("webapp.app-context") or {}).get("user")
        detail = scope.get("webapp.video-detail") or {}
        item = (detail.get("itemInfo") or {}).get("itemStruct") or {}
        if str(item.get("id")) != clip_id or not tiktokfeed._identified(account):
            return {}
        return {"value": _flag(item.get("digged" if kind == "like" else "collected"))}
    except (OSError, ValueError, TypeError, tiktokfeed.FeedError):
        return {}
