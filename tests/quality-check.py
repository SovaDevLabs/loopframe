"""Regression checks for rendition selection, old cache entries and codec fallback."""
import io
import os
import queue
import sys
import tempfile
import threading
import types
import unittest
import urllib.request
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "app" / "qml"))
events = queue.Queue()
sys.modules["pyotherside"] = types.SimpleNamespace(send=lambda *event: events.put(event))
import streamcache
import tiktokfeed


VIDEO = "2345678901234567890"
HD = "https://v.tiktokcdn.com/hd"
AVC = "https://v.tiktokcdn.com/avc"
SD = "https://v.tiktokcdn.com/sd"


def rendition(codec, width, bitrate, url):
    return {"CodecType": codec, "Bitrate": bitrate, "PlayAddr": {
        "Width": width, "Height": int(width * 16 / 9), "UrlList": [url]}}


def clip(*formats):
    return tiktokfeed._clip({"id": VIDEO, "author": {"uniqueId": "example"},
                             "video": {"bitrateInfo": formats}})


class Media(io.BytesIO):
    def __init__(self, value):
        super().__init__(value)
        self.headers = {"Content-Type": "video/mp4", "Content-Length": str(len(value))}


class QualityTests(unittest.TestCase):
    def test_handset_starts_with_avc_until_full_player_proves_fast_hevc(self):
        with tempfile.TemporaryDirectory() as temp, patch.object(streamcache, "_cache", Path(temp)), \
                patch.dict(os.environ, {"XDG_CURRENT_DESKTOP": "Lomiri", "QT_MULTIMEDIA_PREFERRED_PLUGINS": ""}), \
                patch.object(streamcache, "_hevc_start_failures", set()):
            self.assertTrue(streamcache._prefer_avc())
            streamcache.record_fast_hevc()
            self.assertFalse(streamcache._prefer_avc())
            (Path(temp) / "prefer-avc").touch()
            self.assertTrue(streamcache._prefer_avc())

    def test_gstreamer_starts_with_best_avc_and_skips_old_hevc_reserve(self):
        video = clip(rendition("h265_hvc1", 1080, 2_000_000, HD),
                     rendition("h264", 540, 500_000, SD), rendition("h264", 720, 1_000_000, AVC))
        with tempfile.TemporaryDirectory() as temp, patch.object(streamcache, "_cache", Path(temp)), \
                patch.dict(os.environ, {"QT_MULTIMEDIA_PREFERRED_PLUGINS": "gstreamermediaplayer"}), \
                patch.object(tiktokfeed, "open_media", return_value=Media(b"avc video")) as reads:
            dest = Path(temp, VIDEO + ".mp4")
            dest.write_bytes(b"old hevc")
            dest.with_suffix(".quality").write_text(video["qualities"][0])
            dest.with_suffix(".public").write_text("@example")
            self.assertEqual(streamcache.recent_public(), [])
            try:
                streamcache.plan([dict(video, publicRecommendation=True)])
                self.assertEqual(self.result(), Path(temp, VIDEO + "-avc.mp4").as_uri())
                self.assertEqual(reads.call_args.args[0], AVC)
                self.assertEqual(streamcache.record_public(VIDEO)[0]["localPublic"], VIDEO + "-avc")
            finally:
                streamcache.plan([])

    def test_only_decoded_public_files_can_reopen_without_network(self):
        private = clip(rendition("h264", 720, 1_000_000, AVC + "?signed=private"))
        with tempfile.TemporaryDirectory() as temp, patch.object(streamcache, "_cache", Path(temp)), \
                patch.object(tiktokfeed, "open_media", return_value=Media(b"movie")) as network:
            try:
                streamcache.plan([private])
                self.result()
                self.assertEqual(streamcache.record_public(VIDEO), [])
                streamcache.plan([])
                public = dict(private, publicRecommendation=True)
                streamcache.plan([public])
                self.result()
                self.assertEqual(streamcache.recent_public(), [])
                reserve = streamcache.record_public(VIDEO)
                self.assertEqual(len(reserve), 1)
                self.assertEqual(reserve[0]["url"], public["url"])
                self.assertNotIn("signed", str(reserve))
                self.assertEqual(Path(temp, VIDEO + ".public").read_bytes(), b"@example")
                streamcache.plan([])
                network.reset_mock()
                streamcache.plan(reserve)
                self.assertEqual(self.result(), Path(temp, VIDEO + ".mp4").as_uri())
                network.assert_not_called()
                os.utime(Path(temp, VIDEO + ".public"), (1, 1))
                self.assertEqual(streamcache.recent_public(), [])
                streamcache.invalidate(VIDEO)
                self.assertFalse(Path(temp, VIDEO + ".public").exists())
            finally:
                streamcache.plan([])

    def test_two_warm_neighbors_and_progressive_prefix(self):
        body = b"0123456789abcdef"
        clips = [dict(clip(rendition("h264", 720, 1_000_000, AVC + str(i))),
                      id=str(int(VIDEO) + i)) for i in range(4)]
        with tempfile.TemporaryDirectory() as temp, patch.object(streamcache, "_cache", Path(temp)), \
                patch.object(streamcache, "_small_limit", 12), patch.object(streamcache, "_prefix_limit", 8), \
                patch.object(tiktokfeed, "open_media", side_effect=lambda *a, **kw: Media(body)) as network:
            try:
                streamcache.plan(clips)
                ready = {}
                for _ in range(3):
                    kind, key, url, error, _codec = events.get(timeout=3)
                    self.assertEqual((kind, error), ("streamResult", ""))
                    ready[key] = url
                self.assertEqual(ready.keys(), {c["id"] for c in clips[:3]})
                self.assertEqual(network.call_count, 3)
                # Promoting the first neighbor reuses its prepared URL. Even
                # for a large progressive MP4 the initial range is now local.
                streamcache.plan(clips[1:], previous=clips[0])
                promoted = {event[1]: event[2] for event in (events.get(timeout=3) for _ in range(4))}
                url = ready[clips[1]["id"]]
                self.assertEqual(promoted[clips[1]["id"]], url)
                self.assertEqual(promoted[clips[0]["id"]], ready[clips[0]["id"]])
                self.assertEqual(network.call_count, 4)
                for start, end in ((3, 6), (6, 10)):
                    request = urllib.request.Request(url, headers={"Range": f"bytes={start}-{end}"})
                    with urllib.request.urlopen(request) as reply:
                        self.assertEqual(reply.read(), body[start:end + 1])
                    self.assertEqual(network.call_count, 4 if end < 8 else 5)
                self.assertEqual(network.call_args.kwargs["headers"]["Range"], "bytes=8-10")
                # The reverse gesture promotes the previous relay without
                # losing its token or making another upstream request.
                streamcache.plan(clips[:3])
                restored = {event[1]: event[2] for event in (events.get(timeout=3) for _ in range(3))}
                self.assertEqual(ready, restored)
                self.assertEqual(network.call_count, 5)
            finally:
                streamcache.plan([])

    def test_seekable_relay_for_capped_and_unranged_cdn(self):
        source = b"0123456789abcdef"
        def capped(_url, *, headers, timeout):
            start = int(headers["Range"].split("=")[1].split("-")[0])
            end = min(start + 2, len(source) - 1)
            response = Media(source[start:end + 1])
            response.headers["Content-Range"] = f"bytes {start}-{end}/{len(source)}"
            return response
        url = streamcache._relay(HD, len(source))
        try:
            for responder in (capped, lambda *args, **kw: Media(source)):
                with patch.object(tiktokfeed, "open_media", side_effect=responder) as network:
                    with urllib.request.urlopen(urllib.request.Request(url, method="HEAD")) as reply:
                        self.assertEqual(reply.headers["Accept-Ranges"], "bytes")
                    network.assert_not_called()
                    request = urllib.request.Request(url, headers={"Range":"bytes=4-11"})
                    with urllib.request.urlopen(request) as reply:
                        self.assertEqual(reply.status, 206)
                        self.assertEqual(reply.headers["Content-Range"], "bytes 4-11/16")
                        self.assertEqual(reply.read(), source[4:12])
        finally:
            streamcache._relay_sources.pop(streamcache.urlsplit(url).path, None)

    def test_selects_genuine_best_supported_rendition(self):
        avc = rendition("h264", 1080, 3_000_000, AVC)
        hevc = rendition("h265_hvc1", 1080, 2_500_000, HD)
        small = rendition("h264", 540, 4_000_000, SD)
        incompatible = rendition("bytevc2", 2160, 8_000_000, "https://v.tiktokcdn.com/unsupported")
        self.assertEqual(clip(small, incompatible, hevc, avc)["sources"], [AVC, HD, SD])
        self.assertEqual(clip(small, hevc)["qualities"][0], "hevc-1080x1920-2500000")
        self.assertEqual(clip(small)["qualities"], ["avc-540x960-4000000"])
        self.assertEqual(tiktokfeed._video_sources({"width":1080, "height":1920, "playAddr":SD})[1], ["unrated"])

    def result(self):
        kind, clip_id, url, error, codec = events.get(timeout=3)
        self.assertEqual((kind, clip_id, error), ("streamResult", VIDEO, ""))
        self.assertIn(codec, ("avc", "hevc"))
        return url

    def test_cache_upgrade_and_decoder_fallback(self):
        small = clip(rendition("h264", 540, 500_000, SD))
        full = clip(rendition("h265_hvc1", 1080, 1_000_000, HD), rendition("h264", 720, 900_000, AVC))
        with tempfile.TemporaryDirectory() as temp, patch.object(streamcache, "_cache", Path(temp)), \
                patch.object(tiktokfeed, "open_media", side_effect=lambda url, **_: Media(url.encode())) as reads:
            dest = Path(temp, VIDEO + ".mp4")
            dest.write_bytes(b"old unversioned SD cache")
            try:
                streamcache.plan([small])
                self.assertEqual(self.result(), dest.as_uri())
                self.assertEqual(dest.read_bytes(), SD.encode())
                streamcache.plan([full])
                self.assertEqual(self.result(), dest.as_uri())
                self.assertEqual(dest.read_bytes(), HD.encode())
                streamcache.plan([])
                streamcache.plan([full])
                self.result()
                self.assertEqual(reads.call_count, 2)
                self.assertTrue(streamcache.fallback(VIDEO))
                self.assertEqual(self.result(), Path(temp, VIDEO + "-avc.mp4").as_uri())
                self.assertFalse(streamcache.fallback(VIDEO))
                self.assertEqual(reads.call_count, 3)
                self.assertTrue(streamcache.invalidate(VIDEO))
                self.assertEqual(list(Path(temp).iterdir()), [])
            finally:
                streamcache.plan([])

    def test_partial_listing_is_resolved_for_selected_clip(self):
        partial = tiktokfeed._clip({"id":VIDEO, "author":{"uniqueId":"example"}, "video":{"playAddr":SD}})
        full = clip(rendition("h265_hvc1", 1080, 1_500_000, HD), rendition("h264", 720, 900_000, AVC))
        with tempfile.TemporaryDirectory() as temp, patch.object(streamcache, "_cache", Path(temp)), \
                patch.object(tiktokfeed, "open_link", return_value={"clip":full}), \
                patch.object(tiktokfeed, "open_media", side_effect=lambda url, **_: Media(url.encode())):
            try:
                streamcache.plan([partial])
                self.result()
                self.assertEqual(Path(temp, VIDEO + ".mp4").read_bytes(), HD.encode())
            finally:
                streamcache.plan([])

    def test_two_distinct_hevc_start_failures_replan_pending_lookahead(self):
        full = clip(rendition("h265_hvc1", 1080, 1_500_000, HD),
                    rendition("h264", 540, 500_000, SD), rendition("h264", 720, 900_000, AVC))
        second = dict(full, id=str(int(VIDEO) + 1))
        third = dict(full, id=str(int(VIDEO) + 2), sources=[HD + "_pending", AVC, SD])
        only_hevc = dict(clip(rendition("h265_hvc1", 1080, 1_500_000, HD)), id=str(int(VIDEO) + 3))
        started, release = threading.Event(), threading.Event()

        def network(url, **kwargs):
            if url == HD + "_pending":
                started.set()
                if not release.wait(5):
                    raise TimeoutError("test timed out waiting for cancellation")
            return Media(url.encode())

        def delivered(count):
            results = {}
            for _ in range(count):
                kind, clip_id, url, error, codec = events.get(timeout=3)
                self.assertEqual((kind, error), ("streamResult", ""))
                self.assertTrue(url)
                results[clip_id] = codec
            return results

        with tempfile.TemporaryDirectory() as temp, patch.object(streamcache, "_cache", Path(temp)), \
                patch.object(streamcache, "_hevc_start_failures", set()), \
                patch.object(tiktokfeed, "open_media", side_effect=network):
            try:
                # Post-frame failure and a second attempt on the same clip do
                # not establish a device-wide startup problem.
                for early, failures in ((False, 0), (True, 1), (True, 1)):
                    streamcache.plan([full])
                    self.assertEqual(delivered(1), {VIDEO: "hevc"})
                    self.assertTrue(streamcache.fallback(VIDEO, early))
                    self.assertEqual(delivered(1), {VIDEO: "avc"})
                    self.assertEqual(len(streamcache._hevc_start_failures), failures)
                    streamcache.plan([])
                streamcache.plan([second, third])
                self.assertTrue(started.wait(3))
                self.assertEqual(delivered(1), {second["id"]: "hevc"})
                stale = streamcache._tasks[third["id"]]
                self.assertTrue(streamcache.fallback(second["id"], True))
                self.assertEqual(delivered(1), {second["id"]: "avc"})
                streamcache.plan([second, third])
                self.assertEqual(delivered(2), {second["id"]: "avc", third["id"]: "avc"})
                self.assertTrue(stale.cancelled.is_set())
                release.set()
                stale.future.result(timeout=3)
                self.assertFalse(Path(temp, third["id"] + ".mp4").exists())
                self.assertEqual(Path(temp, second["id"] + ".mp4").read_bytes(), HD.encode())
                for entry in (second, third):
                    self.assertEqual(Path(temp, entry["id"] + "-avc.mp4").read_bytes(), AVC.encode())
                    self.assertEqual(Path(temp, entry["id"] + "-avc.quality").read_text(), full["qualities"][1])
                streamcache.plan([only_hevc])
                self.assertEqual(delivered(1), {only_hevc["id"]: "hevc"})
                self.assertFalse(streamcache.fallback(only_hevc["id"], True))
                self.assertEqual(streamcache._hevc_start_failures, {VIDEO, second["id"]})
                streamcache._hevc_start_failures.clear()
                self.assertTrue(streamcache._prefer_avc())
                os.utime(Path(temp) / "prefer-avc", (1, 1))
                self.assertFalse(streamcache._prefer_avc())
            finally:
                release.set()
                streamcache.plan([])


if __name__ == "__main__":
    unittest.main()
