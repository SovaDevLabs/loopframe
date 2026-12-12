"""Public video lists from TikTok's own embedded creator profile."""
import json
import re
import tiktokfeed


def videos(handle):
    if not re.fullmatch(r'[A-Za-z0-9._]{1,32}', handle):
        return {"error": "Проверьте имя автора.", "clips": []}
    try:
        page = tiktokfeed.ORIGIN + "/embed/@" + handle
        with tiktokfeed._open(page, ("tiktok.com",), 9, {"Accept": "text/html"}) as response:
            html = response.read(4 * 1024 * 1024)
        match = re.search(rb'<script\b[^>]*\bid="__FRONTITY_CONNECT_STATE__"[^>]*>(.*?)</script>', html, re.S)
        if not match:
            return {"error": "TikTok не прислал страницу автора.", "clips": []}
        entries = json.loads(match[1]).get("source", {}).get("data", {})
        clips = []
        for data in entries.values():
            if not isinstance(data, dict):
                continue
            for item in data.get("videoList") or []:
                if item.get("privateItem") or str(item.get("authorUniqueId", "")).lower() != handle.lower():
                    continue
                clip = tiktokfeed._clip({"id": item.get("id"), "desc": item.get("desc"),
                                        "author": {"uniqueId": item["authorUniqueId"]},
                                        "video": {"playAddr": item.get("playAddr"), "cover": item.get("coverUrl")}})
                if clip:
                    clips.append(clip)
        return {"clips": clips, "error": "" if clips else "У автора нет доступных видео."}
    except (OSError, ValueError, TypeError, tiktokfeed.FeedError):
        return {"error": "Не удалось получить ролики автора.", "clips": []}
