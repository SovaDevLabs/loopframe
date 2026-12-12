"""Native reads of TikTok's own For You, video-detail and recommendation responses."""
import http.cookiejar
import json
import os
import re
import sqlite3
import time
import urllib.parse
import urllib.request
from pathlib import Path

ORIGIN = "https://www.tiktok.com"
USER_AGENT = ("Mozilla/5.0 (X11; Linux aarch64) AppleWebKit/537.36 "
              "(KHTML, like Gecko) QtWebEngine/5.15.17 Chrome/87.0.4280.144 Safari/537.36")
_MEDIA = ("tiktok.com", "tiktokv.com", "tiktokv.us", "tiktokcdn.com", "tiktokcdn-us.com",
          "tiktokcdn-eu.com", "tiktokcdn-in.com", "byteoversea.com", "ibytedtos.com",
          "muscdn.com", "musical.ly", "byteicdn.com", "tiktokcdn-us.net", "tiktokcdn-eu.net")
_SCOPE = re.compile(rb'<script\b[^>]*\bid=["\']__UNIVERSAL_DATA_FOR_REHYDRATION__["\'][^>]*>(.*?)</script>', re.S | re.I)
_VIDEO = re.compile(r'^/@[\w.-]{1,32}/(?:video|photo)/(\d{10,22})/?$', re.ASCII)
def _new_jar():
    return http.cookiejar.CookieJar(policy=http.cookiejar.DefaultCookiePolicy(
        strict_ns_domain=http.cookiejar.DefaultCookiePolicy.DomainStrictNonDomain))


_jar = _new_jar()
_context = {}
_seen = set()
_signed_in = False
_profile_problem = ""


class FeedError(Exception):
    pass


def _safe(url, suffixes):
    try:
        parts = urllib.parse.urlsplit(url)
        host = (parts.hostname or '').lower()
        return (parts.scheme == "https" and parts.port in (None, 443) and parts.username is None
                and parts.password is None and not re.search(r'[\x00-\x20\\]', url)
                and any(host == d or host.endswith("." + d) for d in suffixes))
    except (ValueError, TypeError):
        return False


class _Redirects(urllib.request.HTTPRedirectHandler):
    def __init__(self, suffixes):
        self.suffixes = suffixes

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        if not _safe(newurl, self.suffixes):
            raise FeedError("TikTok перенаправил запрос за пределы сервиса.")
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def _open(url, suffixes, timeout, headers, jar=None):
    if not _safe(url, suffixes):
        raise FeedError("Недопустимый адрес TikTok.")
    cookies = _jar if jar is None else jar
    opener = urllib.request.build_opener(_Redirects(suffixes), urllib.request.HTTPCookieProcessor(cookies))
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT, "Referer": ORIGIN + "/", **headers})
    return opener.open(req, timeout=timeout)


def open_media(url, *, timeout=10, headers=None):
    return _open(url, _MEDIA, timeout, headers or {})


def _page(url, *, jar=None, timeout=9):
    with _open(url, ("tiktok.com",), timeout, {"Accept": "text/html"}, jar) as response:
        raw = response.read(8 * 1024 * 1024)
    match = _SCOPE.search(raw)
    if not match:
        raise FeedError("TikTok не прислал данные страницы. Попробуйте позже.")
    return json.loads(match[1]).get("__DEFAULT_SCOPE__", {})


def _api(path, params):
    address = ORIGIN + path + "?" + urllib.parse.urlencode(params)
    with _open(address, ("tiktok.com",), 8, {"Accept": "application/json"}) as response:
        body = response.read(6 * 1024 * 1024)
    return json.loads(body) if body else {}


def _profile_rows(database, query):
    conn = sqlite3.connect(database.as_uri() + "?mode=ro", uri=True, timeout=0.25)
    try:
        try:
            return list(conn.execute(query))
        except sqlite3.OperationalError as err:
            if "locked" not in str(err):
                raise
    finally:
        conn.close()

    # Chromium can hold an exclusive SQLite lock even while idle. Read a stable
    # snapshot of the app-owned DB in memory. Never open a live WAL/transaction,
    # write out credentials, or interfere with the profile's database locks.
    def stamp():
        stat = database.stat()
        if stat.st_size > 16 * 1024 * 1024:
            raise OSError("Profile too large for a snapshot")
        for suffix in ("-wal", "-journal"):
            journal = database.with_name(database.name + suffix)
            if journal.exists() and journal.stat().st_size:
                raise OSError("Profile transaction in progress")
        return stat.st_ino, stat.st_size, stat.st_mtime_ns, stat.st_ctime_ns

    before = stamp()
    raw = database.read_bytes()
    if stamp() != before:
        raise OSError("Profile changed during snapshot")
    snapshot = sqlite3.connect(":memory:")
    try:
        snapshot.deserialize(raw)
        return list(snapshot.execute(query))
    finally:
        snapshot.close()


def _load_profile():
    """Only import this app's own, unencrypted QtWebEngine profile cookies, on this device."""
    global _jar
    replacement = _new_jar()
    data = Path(os.environ.get("XDG_DATA_HOME") or Path.home() / ".local/share")
    if data.name != "loopframe.sovadev":
        data /= "loopframe.sovadev"
    database = data / "QtWebEngine" / "tiktok" / "Cookies"
    if not database.is_file():
        _jar = replacement
        return False
    query = ("SELECT host_key,path,name,value,expires_utc,is_secure FROM cookies "
             "WHERE host_key='tiktok.com' OR host_key LIKE '%.tiktok.com'")
    rows = _profile_rows(database, query)
    session = False
    for host, path, name, value, expires, secure in rows:
        expires = int(expires / 1000000) - 11644473600 if expires else None
        if expires is not None and expires <= time.time():
            continue
        if not value:
            if name in ("sessionid", "sessionid_ss", "sid_tt"):
                raise FeedError("Сеанс защищён хранилищем TikTok. Нужен повторный вход.")
            continue
        cookie = http.cookiejar.Cookie(0, name, value, None, False, host, host.startswith("."),
                                       host.startswith("."), path or "/", True, bool(secure),
                                       expires, expires is None, None, None, {}, False)
        replacement.set_cookie(cookie)
        session = session or name in ("sessionid", "sessionid_ss", "sid_tt", "sid_guard", "uid_tt", "passport_auth_status")
    _jar = replacement
    return session


def _urls(value):
    if isinstance(value, str):
        return [value] if _safe(value, _MEDIA) else []
    if isinstance(value, dict):
        value = value.get("UrlList", value.get("urlList", []))
    if isinstance(value, list):
        return [u for u in value if isinstance(u, str) and _safe(u, _MEDIA)]
    return []


def _video_sources(video):
    """Prefer HD MP4 renditions that the Redmi's MediaTek decoder supports."""
    formats = []

    def add(codec, width, height, bitrate, urls):
        if not urls:
            return
        codec = str(codec or "").lower()
        if codec in ("h264", "avc", "avc1"):
            codec = "avc"
        elif codec in ("h265", "hevc", "h265_hvc1", "hvc1", "hev1"):
            codec = "hevc"
        else:
            return
        try:
            w, h, rate = int(width or 0), int(height or 0), int(bitrate or 0)
        except (ValueError, TypeError):
            return
        short, long = sorted((w, h))
        if short <= 0 or long > 3840 or short > 2160:
            return
        # The panel is 1080 px across. Use a closer-size rendition first at
        # equal effective resolution, and prefer AVC at equal dimensions.
        rank = (min(short, 1080), -abs(short - 1080), codec == "avc", rate)
        formats.append((rank, f"{codec}-{w}x{h}-{rate}", urls))

    for fmt in video.get("bitrateInfo") or []:
        if not isinstance(fmt, dict):
            continue
        addr = fmt.get("PlayAddr")
        if isinstance(addr, dict):
            add(fmt.get("CodecType"), addr.get("Width"), addr.get("Height"), fmt.get("Bitrate"), _urls(addr))
    primary = video.get("PlayAddrStruct") or {}
    if not isinstance(primary, dict):
        primary = {}
    primary_urls = _urls(primary) + _urls(video.get("playAddr"))
    add(video.get("codecType"), primary.get("Width") or video.get("width"),
        primary.get("Height") or video.get("height"), video.get("bitrate"), primary_urls)
    sources = {}
    for _, quality, urls in sorted(formats, key=lambda fmt: fmt[0], reverse=True):
        for url in urls:
            sources.setdefault(url, quality)
    for url in primary_urls + _urls(video.get("downloadAddr")):
        sources.setdefault(url, "unrated")
    return list(sources), list(sources.values())


def _clip(item):
    if not isinstance(item, dict):
        return None
    clip_id = str(item.get("id", ""))
    video = item.get("video")
    author_info = item.get("author")
    if not isinstance(video, dict) or not isinstance(author_info, dict):
        return None
    author = str(author_info.get("uniqueId") or "")
    if not re.fullmatch(r'\d{10,22}', clip_id) or not re.fullmatch(r'[\w.-]{1,32}', author, re.ASCII):
        return None
    sources, qualities = _video_sources(video)
    if not sources or item.get("imagePost"):
        return None
    clip = {"id": clip_id, "url": ORIGIN + "/@" + author + "/video/" + clip_id,
            "author": "@" + author, "description": str(item.get("desc") or "")[:1000],
            "source": sources[0], "sources": sources, "qualities": qualities, "cover": (_urls(video.get("cover")) or [""])[0],
            "duration": int(video.get("duration") or 0)}
    for flag in ("digged", "collected"):
        value = item.get(flag)
        if isinstance(value, bool):
            clip[flag] = value
        elif isinstance(value, int) and value in (0, 1):
            clip[flag] = bool(value)
    return clip


def _batch(items, *, public=False):
    result = []
    for item in items:
        try:
            clip = _clip(item)
        except (ValueError, TypeError):
            continue
        if clip and clip["id"] not in _seen:
            if public:
                clip["publicRecommendation"] = True
                clip.pop("digged", None)
                clip.pop("collected", None)
            result.append(clip)
            _seen.add(clip["id"])
    return result


def _reply(clips=None, error=""):
    return {"clips": clips or [], "authenticated": _signed_in, "error": error, "accountIssue": _profile_problem}


def _for_you_rows(scope):
    video = scope.get("webapp.foryou.video") or {}
    return video.get("itemList") or video.get("item_list") or []


def public_start():
    """Fetch a public starter batch without reading or changing the account's cookies."""
    if _seen:
        return []
    try:
        scope = _page(ORIGIN + "/foryou", jar=_new_jar(), timeout=5)
        return _batch(_for_you_rows(scope), public=True)
    except (OSError, ValueError, TypeError, FeedError):
        return []


def _identified(account):
    if not isinstance(account, dict):
        return False
    numeric = account.get("uid") or account.get("user_id_str") or account.get("user_id")
    secure = account.get("secUid") or account.get("sec_user_id")
    return bool(re.fullmatch(r"[1-9]\d{4,24}", str(numeric or "")) or
                isinstance(secure, str) and len(secure) > 12 and secure.strip() == secure)


def _session_confirmed(language):
    result = _api("/passport/web/account/info/", {"aid":1988,"app_name":"tiktok_web",
                                                 "app_language":language or "ru"})
    return result.get("message") == "success" and _identified(result.get("data"))


def verify_persisted():
    """Confirm the native reader can reopen the on-device session before closing sign-in."""
    try:
        _load_profile()
        if not len(_jar):
            return False
        try:
            if _session_confirmed("ru"):
                return True
        except (OSError, ValueError, FeedError):
            pass
        scope = _page(ORIGIN + "/foryou")
        return _identified((scope.get("webapp.app-context") or {}).get("user"))
    except (OSError, sqlite3.Error, ValueError, TypeError, FeedError):
        return False


def start():
    global _context, _signed_in, _profile_problem
    _seen.clear()
    _signed_in = False
    _context = {}
    _profile_problem = ""
    try:
        try:
            session = _load_profile()
        except (sqlite3.Error, OSError, FeedError):
            # A live Chromium profile may be between transactions. A previously
            # loaded jar may still be used only after fresh server verification.
            session = bool(len(_jar))
            _profile_problem = "Не удалось прочитать сеанс аккаунта на телефоне."
        anonymous_request = not len(_jar)
        scope = _page(ORIGIN + "/foryou")
        _context = scope.get("webapp.app-context") or {}
        user = _context.get("user") or {}
        _signed_in = _identified(user)
        if session and not _signed_in:
            try:
                _signed_in = _session_confirmed(_context.get("language"))
                _profile_problem = "" if _signed_in else "TikTok не подтвердил сеанс. Войдите в аккаунт."
            except (OSError, ValueError, FeedError):
                _profile_problem = "TikTok не подтвердил сеанс аккаунта."
        # A CDN may return an anonymous SSR pair even for a valid passport
        # session. Require an authenticated recommendation response in that case.
        if _signed_in and not _identified(user):
            return more()
        clips = _batch(_for_you_rows(scope), public=anonymous_request and not _signed_in)
        return _reply(clips) if clips else more()
    except FeedError as err:
        return _reply(error=str(err))
    except (OSError, ValueError, TypeError):
        return _reply(error="Не удалось загрузить ленту. Проверьте подключение и повторите.")


def more():
    try:
        language = _context.get("language") or "ru"
        params = {"aid":_context.get("appId") or 1988, "app_name":"tiktok_web", "count":16,
                  "channel":"tiktok_web", "device_platform":"web_pc", "from_page":"fyp",
                  "app_language":language, "language":language, "region":_context.get("region",""),
                  "device_id":_context.get("wid",""), "odinId":_context.get("odinId",""),
                  "WebIdLastTime":_context.get("webIdCreatedTime","")}
        data = _api("/api/recommend/item_list/", params)
        clips = _batch(data.get("itemList") or data.get("item_list") or [])
        if not clips and not _signed_in:
            # The HTML entry page can contain a fresh server-selected batch even
            # when the site's JSON endpoint has no more items for this session.
            scope = _page(ORIGIN + "/foryou")
            clips = _batch(_for_you_rows(scope))
        return dict(_reply(clips, "" if clips else "TikTok пока не прислал новых рекомендаций."), empty=not clips)
    except (OSError, ValueError, TypeError, FeedError):
        return dict(_reply(error="Не удалось получить следующую подборку TikTok."), empty=True)


def _post_url(text):
    if len(text) > 4000:
        raise FeedError("Ссылка слишком длинная.")
    for candidate in re.findall(r'https://[^\s<>"«»]+', text):
        url = candidate.rstrip(")]}.,!;")
        if not _safe(url, ("tiktok.com",)):
            continue
        parts = urllib.parse.urlsplit(url)
        if parts.hostname in ("vm.tiktok.com", "vt.tiktok.com") and re.fullmatch(r'/[\w-]+/?', parts.path, re.ASCII):
            return "https://" + parts.hostname + parts.path
        if parts.hostname in ("www.tiktok.com", "m.tiktok.com", "tiktok.com"):
            if _VIDEO.fullmatch(parts.path) or re.fullmatch(r'/t/[\w-]+/?', parts.path, re.ASCII):
                return ORIGIN + parts.path
            m = re.fullmatch(r'/player/v1/(\d{10,22})/?', parts.path)
            if m:
                return ORIGIN + "/@_/video/" + m[1]
    raise FeedError("Вставьте ссылку на ролик TikTok.")


def open_link(text):
    try:
        url = _post_url(text)
        scope = _page(url)
        info = scope.get("webapp.video-detail") or {}
        item = (info.get("itemInfo") or {}).get("itemStruct") or {}
        if item.get("imagePost"):
            raise FeedError("По этой ссылке фотопубликация. Выберите видео.")
        clip = _clip(item)
        if not clip:
            raise FeedError("TikTok не открыл этот ролик.")
        return {"clip": clip, "error": ""}
    except FeedError as err:
        return {"clip": None, "error": str(err)}
    except (OSError, ValueError, TypeError):
        return {"clip": None, "error": "Не удалось открыть ссылку. Проверьте подключение и доступность ролика."}


def page_batch(rows):
    clips = _batch(rows)
    return _reply(clips, "" if clips else "TikTok пока не прислал новых рекомендаций.")
