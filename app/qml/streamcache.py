"""Prepare the current clip and its next two neighbors off Qt's render thread."""
import http.client
import http.server
import os
import re
import secrets
import tempfile
import threading
import time
from contextlib import nullcontext
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from urllib.parse import unquote, urlsplit

import pyotherside
import tiktokfeed


_cache = Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache")
if _cache.name != "loopframe.sovadev":
    _cache /= "loopframe.sovadev"
_cache /= "video-v1"
_small_limit = 32 * 1024 * 1024
_prefix_limit = 1024 * 1024
_reserve_count = 3
_reserve_age = 24 * 3600
_prepare_budget = 20
_attempt_timeout = 6
_pool = ThreadPoolExecutor(max_workers=3, thread_name_prefix="clip")
_lock = threading.RLock()
_wanted = set()
_tasks = {}
_ready = {}
_relay_sources = {}
_server = None
_hevc_start_failures = set()


def _send(clip_id, url="", error="", quality=""):
    codec = quality.split("-", 1)[0]
    pyotherside.send("streamResult", clip_id, url, error, codec if codec in ("avc", "hevc") else "")


def _response_span(response):
    value = response.headers.get("Content-Range")
    if value:
        match = re.fullmatch(r"bytes (\d+)-(\d+)/(\d+)", value)
        if not match:
            raise ValueError("unexpected range")
        start, end, size = map(int, match.groups())
        if not 0 <= start <= end < size:
            raise ValueError("invalid range")
        return start, end, size
    size = int(response.headers.get("Content-Length", 0))
    return 0, size - 1, size


def _blocks(source, start, end, total, first=None):
    # Some CDN servers cap a response at a few hundred KiB even when the
    # client requested the whole file. Report one continuous span to Qt.
    while start <= end:
        request = nullcontext(first) if first is not None else tiktokfeed.open_media(
            source, timeout=_attempt_timeout, headers={"Range": f"bytes={start}-{end}"})
        first = None
        with request as response:
            origin, last, size = _response_span(response)
            if size != total or not origin <= start <= last:
                raise ValueError("unexpected media range")
            # A CDN may ignore a Range request and send a complete 200 response.
            skip = start - origin
            while skip:
                block = response.read(min(skip, 128 * 1024))
                if not block:
                    raise ValueError("incomplete media")
                skip -= len(block)
            stop = min(end, last)
            while start <= stop:
                block = response.read1(min(128 * 1024, stop - start + 1))
                if not block:
                    raise ValueError("incomplete media")
                start += len(block)
                yield block


class Relay(http.server.BaseHTTPRequestHandler):
    """Serve large clips progressively. Only app-selected CDN URLs may be read."""
    def log_message(self, *args):
        pass

    def do_HEAD(self):
        self._serve(False)

    def do_GET(self):
        self._serve(True)

    def _serve(self, body):
        with _lock:
            entry = _relay_sources.get(self.path)
        if not entry:
            self.send_error(404)
            return
        source, size, prefix = entry
        ranges = self.headers.get("Range", "")
        match = re.fullmatch(r"bytes=(\d*)-(\d*)", ranges)
        if ranges and (not match or not any(match.groups())):
            self.send_error(416)
            return
        sent = False
        try:
            if size:
                start, end = 0, size - 1
                if match:
                    if match[1]:
                        start = int(match[1])
                        if match[2]:
                            end = min(end, int(match[2]))
                    else:
                        start = max(0, size - int(match[2]))
                if start > end:
                    self.send_error(416)
                    return
                self.send_response(206 if match else 200)
                self.send_header("Content-Type", "video/mp4")
                self.send_header("Content-Length", str(end - start + 1))
                self.send_header("Accept-Ranges", "bytes")
                if match:
                    self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
                self.end_headers()
                sent = True
                if body:
                    cached_end = min(end + 1, len(prefix))
                    if start < cached_end:
                        self.wfile.write(prefix[start:cached_end])
                        start = cached_end
                    for block in _blocks(source, start, end, size):
                        self.wfile.write(block)
                return
            with tiktokfeed.open_media(source, timeout=12, headers={"Range": ranges or "bytes=0-"}) as remote:
                if remote.status not in (200, 206):
                    self.send_error(502)
                    return
                self.send_response(remote.status)
                for key in ("Content-Type", "Content-Length", "Content-Range", "Accept-Ranges"):
                    if remote.headers.get(key):
                        self.send_header(key, remote.headers[key])
                self.end_headers()
                sent = True
                if body:
                    while True:
                        block = remote.read(128 * 1024)
                        if not block:
                            break
                        self.wfile.write(block)
        except (BrokenPipeError, ConnectionResetError):
            pass
        except Exception:
            if not sent:
                self.send_error(502)


def _relay(source, size, prefix=b""):
    global _server
    with _lock:
        if _server is None:
            _server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Relay)
            threading.Thread(target=_server.serve_forever, daemon=True).start()
        path = "/" + secrets.token_urlsafe(24) + ".mp4"
        _relay_sources[path] = (source, size, prefix)
        return "http://127.0.0.1:%s%s" % (_server.server_port, path)


class Download:
    def __init__(self, clip, current, *, avc_only=False, prefer_avc=False):
        self.cancelled = threading.Event()
        self.future = None
        self.clip = clip
        self.public = clip.get("publicRecommendation") is True
        self.requested = _quality(clip)
        self.current = current
        self.avc_only = avc_only
        self.prefer_avc = prefer_avc
        self.used = ""
        self.url = ""
        self.size = 0
        self.prefix = b""

    def check(self):
        if self.cancelled.is_set():
            raise InterruptedError()


def _quality(clip):
    return next(iter(clip.get("qualities") or []), "")


def _mainline_gstreamer():
    return "gstreamermediaplayer" in os.environ.get("QT_MULTIMEDIA_PREFERRED_PLUGINS", "")


def _candidates(clip):
    sources = clip.get("sources") or []
    labels = clip.get("qualities") or []
    options = {src: labels[i] if i < len(labels) else "" for i, src in enumerate(sources) if src}
    if clip.get("source"):
        options.setdefault(clip["source"], "")
    return options.items()


def _download(job, source, dest, deadline, quality):
    """Return a local URI or None to stream a validated source progressively."""
    job.check()
    timeout = min(_attempt_timeout, deadline - time.monotonic())
    if timeout <= 0:
        raise TimeoutError()
    with tiktokfeed.open_media(source, timeout=timeout, headers={"Range": "bytes=0-"}) as response:
        job.check()
        content_type = response.headers.get("Content-Type", "").split(";")[0]
        if content_type not in ("video/mp4", "application/octet-stream", "video/quicktime"):
            raise ValueError("unsupported response")
        origin, _, size = _response_span(response)
        if origin != 0:
            raise ValueError("unexpected first byte")
        job.size = size
        if size <= 0:
            return None
        if size > _small_limit:
            # Keep opening bytes from the validated connection so the player
            # can immediately read the MP4 header on a warm swipe.
            limit = min(size, 128 * 1024 if job.current else _prefix_limit)
            started = time.monotonic()
            prefix = bytearray()
            for block in _blocks(source, 0, limit - 1, size, response):
                job.check()
                prefix.extend(block)
                if time.monotonic() - started > (0.25 if job.current else 1.5):
                    break
            job.prefix = bytes(prefix)
            return None
        with tempfile.NamedTemporaryFile(dir=dest.parent, prefix=dest.stem + "-",
                                         suffix=".part", delete=False) as file:
            part = Path(file.name)
            started = time.monotonic()
            try:
                for block in _blocks(source, 0, size - 1, size, response):
                    job.check()
                    file.write(block)
                    now = time.monotonic()
                    if file.tell() < size and (now >= deadline or
                            (job.current and now - started >= 1.0 and file.tell() < size * 3 // 4)):
                        file.seek(0)
                        job.prefix = file.read(_prefix_limit)
                        return None
                file.flush()
                with _lock:
                    job.check()
                    marker = dest.with_suffix(".quality")
                    marker.unlink(missing_ok=True)
                    dest.with_suffix(".public").unlink(missing_ok=True)
                    part.replace(dest)
                    if quality:
                        marker.write_text(quality, encoding="ascii")
                return dest.as_uri()
            finally:
                part.unlink(missing_ok=True)


def _prepare(clip_id, job):
    url = ""
    progressive = ""
    error = "Не удалось загрузить видео с сервера TikTok."
    try:
        job.check()
        _cache.mkdir(parents=True, mode=0o700, exist_ok=True)
        if job.clip.get("localPublic"):
            stem = job.clip["localPublic"]
            if stem in (clip_id, clip_id + "-avc"):
                dest = _cache / (stem + ".mp4")
                with _lock:
                    row = _public_row(dest)
                    if row and row["author"] == job.clip.get("author"):
                        url = dest.as_uri()
                        job.used = row["qualities"][0]
            return
        if job.requested == "unrated" and job.clip.get("url") and not job.avc_only:
            # Embedded creator lists only carry a default URL. The canonical
            # detail page contains the actual alternative encodings.
            detail = tiktokfeed.open_link(job.clip["url"]).get("clip")
            job.check()
            if detail and detail["id"] == clip_id:
                job.clip = detail
        candidates = [(src, label) for src, label in _candidates(job.clip)
                      if not job.avc_only or label.startswith("avc-")]
        if job.prefer_avc:
            # Retain resolution/bitrate ordering within each codec.
            mainline = _mainline_gstreamer()
            candidates.sort(key=lambda option: (not option[1].startswith("avc-"),
                                                mainline and option[1].startswith("hevc-")))
        deadline = time.monotonic() + _prepare_budget
        for source, label in candidates[:12]:
            if time.monotonic() >= deadline:
                break
            alternate = (job.avc_only or job.prefer_avc) and label.startswith("avc-")
            dest = _cache / (clip_id + ("-avc.mp4" if alternate else ".mp4"))
            with _lock:
                job.check()
                try:
                    cached = dest.with_suffix(".quality").read_text(encoding="ascii")
                except (OSError, UnicodeError):
                    cached = None
                if cached == label and dest.is_file() and dest.stat().st_size:
                    dest.touch()
                    url = dest.as_uri()
                    job.used = label
                    break
            try:
                result = _download(job, source, dest, deadline, label)
                if result is None:
                    progressive = source
                else:
                    url = result
                job.used = label
                break
            except InterruptedError:
                raise
            except (OSError, ValueError, http.client.HTTPException, tiktokfeed.FeedError):
                continue
    except InterruptedError:
        pass
    except OSError:
        error = "Не удалось записать видео в кэш телефона."
    finally:
        with _lock:
            if _tasks.get(clip_id) is job:
                del _tasks[clip_id]
                if progressive:
                    try:
                        url = _relay(progressive, job.size, job.prefix)
                        job.prefix = b""
                    except OSError:
                        error = "Не удалось открыть локальный поток видео."
                if url:
                    job.url = url
                    _ready[clip_id] = job
                _send(clip_id, url, "" if url else error, job.used)
        _prune()


def _public_row(video):
    match = re.fullmatch(r"([0-9]{10,22})(?:-avc)?", video.stem)
    if not match:
        return None
    try:
        marker = video.with_suffix(".public")
        if time.time() - marker.stat().st_mtime > _reserve_age or video.stat().st_size <= 0:
            return None
        handle = marker.read_text(encoding="ascii")
        quality = video.with_suffix(".quality").read_text(encoding="ascii")
        if not re.fullmatch(r"@[A-Za-z0-9._]{1,32}", handle):
            return None
        if not re.fullmatch(r"(?:avc|hevc)-\d+x\d+-\d+|unrated", quality):
            return None
    except (OSError, UnicodeError):
        return None
    return {"id": match[1], "author": handle, "url": f"https://www.tiktok.com/{handle}/video/{match[1]}",
            "publicRecommendation": True, "localPublic": video.stem, "qualities": [quality]}


def recent_public():
    """Return up to three decoded public feed clips for offline startup."""
    with _lock:
        rows = {}
        try:
            markers = sorted(_cache.glob("*.public"), key=lambda p: p.stat().st_mtime, reverse=True)
            for marker in markers:
                row = _public_row(marker.with_suffix(".mp4"))
                # Older installs could mark an HEVC clip immediately before
                # their software decoder locked. Prefer a fresh network choice
                # over reopening that same local file on GStreamer.
                if row and not (_mainline_gstreamer() and row["qualities"][0].startswith("hevc-")):
                    rows.setdefault(row["id"], row)
                if len(rows) == _reserve_count:
                    break
        except OSError:
            pass
        return list(rows.values())


def record_public(clip_id):
    with _lock:
        job = _ready.get(clip_id)
        if job and job.public and job.url.startswith("file:"):
            dest = Path(unquote(urlsplit(job.url).path))
            handle = job.clip.get("author", "")
            if dest.parent == _cache and re.fullmatch(r"@[A-Za-z0-9._]{1,32}", handle):
                try:
                    # Preserve only the public handle. CDN addresses and post
                    # captions are never written to the offline catalog.
                    dest.with_suffix(".public").write_text(handle, encoding="ascii")
                except OSError:
                    pass
        return recent_public()


def _prune():
    with _lock:
        try:
            files = sorted(_cache.glob("*.mp4"), key=lambda f: f.stat().st_mtime, reverse=True)
            pinned = {row["localPublic"] for row in recent_public()}
            for part in _cache.glob("*.part"):
                if time.time() - part.stat().st_mtime > 3600:
                    part.unlink(missing_ok=True)
            for i, file in enumerate(files):
                if (file.stem not in pinned and file.stem.split("-")[0] not in _wanted and
                        (i >= 4 or time.time()-file.stat().st_mtime > 86400)):
                    file.unlink(missing_ok=True)
                    file.with_suffix(".quality").unlink(missing_ok=True)
                    file.with_suffix(".public").unlink(missing_ok=True)
        except OSError:
            pass


def _drop(clip_id):
    job = _tasks.pop(clip_id, None)
    if job is not None:
        job.cancelled.set()
        job.future.cancel()
    ready = _ready.pop(clip_id, None)
    if ready:
        _relay_sources.pop(urlsplit(ready.url).path, None)


def invalidate(clip_id):
    if not isinstance(clip_id, str) or not re.fullmatch(r"[0-9]{10,22}", clip_id):
        return False
    with _lock:
        _drop(clip_id)
        try:
            for stem in (clip_id, clip_id + "-avc"):
                for suffix in (".mp4", ".quality", ".public"):
                    (_cache / (stem + suffix)).unlink(missing_ok=True)
        except OSError:
            return False
    return True


def fallback(clip_id, before_first_frame=False):
    """Try compatible AVC after a native failure while playing HEVC."""
    with _lock:
        ready = _ready.get(clip_id)
        if not ready or not ready.used.startswith("hevc-"):
            return False
        if before_first_frame and len(_hevc_start_failures) < 2:
            _hevc_start_failures.add(clip_id)
            if len(_hevc_start_failures) == 2:
                try:
                    (_cache / "prefer-avc").touch()
                except OSError:
                    pass
        if not any(label.startswith("avc-") for _, label in _candidates(ready.clip)):
            return False
        _drop(clip_id)
        job = Download(ready.clip, ready.current, avc_only=True)
        job.requested = ready.requested
        _tasks[clip_id] = job
        job.future = _pool.submit(_prepare, clip_id, job)
        return True


def _recent_codec_hint(name):
    try:
        return time.time() - (_cache / name).stat().st_mtime < 7 * 86400
    except OSError:
        return False


def record_fast_hevc():
    # A full-size HEVC frame rendered promptly by the system player proves
    # more than a decoder capability list. The tiny preview is independent.
    if _recent_codec_hint("fast-hevc"):
        return
    try:
        (_cache / "fast-hevc").touch()
    except OSError:
        pass


def _prefer_avc():
    if _mainline_gstreamer() or len(_hevc_start_failures) >= 2 or _recent_codec_hint("prefer-avc"):
        return True
    # Start a Lomiri handset with its best AVC stream. A slow or unusable
    # HEVC decoder can otherwise hold the first full frame for several seconds.
    return os.environ.get("XDG_CURRENT_DESKTOP") == "Lomiri" and not _recent_codec_hint("fast-hevc")


def plan(clips, previous=None):
    global _wanted
    with _lock:
        valid = [c for c in clips[:3] if c and isinstance(c.get("id"), str)
                 and re.fullmatch(r"[0-9]{10,22}", c["id"])]
        if (previous and isinstance(previous.get("id"), str) and re.fullmatch(r"[0-9]{10,22}", previous["id"])
                and all(previous["id"] != c["id"] for c in valid)):
            # Keep the actual last file/relay alive during a forward handoff
            # and available immediately if the viewer reverses direction.
            valid.append(previous)
        _wanted = {c["id"] for c in valid}
        prefer_avc = _prefer_avc()
        for key in (_tasks.keys() | _ready.keys()) - _wanted:
            _drop(key)
        for i, clip in enumerate(valid):
            key = clip["id"]
            job = _tasks.get(key) or _ready.get(key)
            if job:
                # Keep the current decoded surface. A queued or newly promoted
                # look-ahead can still be replaced before its surface is opened.
                replan = False
                if prefer_avc and (i or not job.current) and not (job.avc_only or job.prefer_avc):
                    quality = job.used or _quality(job.clip)
                    replan = (quality == "unrated" and not job.url or
                              quality.startswith("hevc-") and
                              any(label.startswith("avc-") for _, label in _candidates(job.clip)))
                if (replan or job.requested != _quality(clip) or
                        job.clip.get("localPublic") != clip.get("localPublic") or
                        job.url.startswith("file:") and not Path(unquote(urlsplit(job.url).path)).is_file()):
                    _drop(key)
                    job = None
                else:
                    job.current = i == 0
            if job and job.url:
                _send(key, job.url, quality=job.used)
            elif key not in _tasks:
                job = Download(clip, i == 0, prefer_avc=prefer_avc)
                _tasks[key] = job
                job.future = _pool.submit(_prepare, key, job)
