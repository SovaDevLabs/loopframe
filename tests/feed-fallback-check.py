"""Verify feed provenance and cookie isolation without contacting TikTok."""
import http.cookiejar
import io
import json
from pathlib import Path
import sys
import unittest
import urllib.request
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "app" / "qml"))
import tiktokfeed as feed


def cookie(name):
    return http.cookiejar.Cookie(0, name, "fixture", None, False, ".tiktok.com", True, True,
                                 "/", True, True, None, True, None, None, {}, False)


def scope(user, field="itemList"):
    row = {"id": "123456789012345", "author": {"uniqueId": "fixture"},
           "video": {"playAddr": "https://example.tiktokcdn.com/test.mp4"},
           "digged": True, "collected": True}
    return {"webapp.app-context": {"user": user}, "webapp.foryou.video": {field: [row]}}


class FirstBatchTests(unittest.TestCase):
    def setUp(self):
        state = patch.multiple(feed, _jar=feed._new_jar(), _seen=set(), _signed_in=False,
                               _context={}, _profile_problem="")
        state.start()
        self.addCleanup(state.stop)
        feed._jar.set_cookie(cookie("account_fixture"))
        profile = patch.object(feed, "_load_profile", return_value=True)
        profile.start()
        self.addCleanup(profile.stop)

    def test_signed_in_html_supplies_personal_rows(self):
        for field in ("itemList", "item_list"):
            with self.subTest(field=field), patch.object(feed, "_page", return_value=scope({"uid": "1234567"}, field)):
                reply = feed.start()
                self.assertTrue(reply["authenticated"])
                self.assertTrue(reply["clips"][0]["digged"])
                self.assertNotIn("publicRecommendation", reply["clips"][0])

    def test_verified_account_with_anonymous_html_uses_isolated_public_starter(self):
        with patch.object(feed, "_page", return_value=scope({})), \
                patch.object(feed, "_session_confirmed", return_value=True), patch.object(feed, "_api", return_value={}):
            initial = feed.start()
        self.assertTrue(initial["authenticated"])
        self.assertTrue(initial["empty"])
        self.assertFalse(initial["clips"])
        original = feed._jar

        def serve_public(opener, request, timeout):
            cookies = next(h.cookiejar for h in opener.handlers if isinstance(h, urllib.request.HTTPCookieProcessor))
            self.assertIsNot(cookies, original)
            self.assertEqual(len(cookies), 0)
            self.assertEqual(request.full_url, feed.ORIGIN + "/foryou")
            cookies.set_cookie(cookie("guest_fixture"))
            body = json.dumps({"__DEFAULT_SCOPE__": scope({})}).encode()
            return io.BytesIO(b'<script id="__UNIVERSAL_DATA_FOR_REHYDRATION__">' + body + b'</script>')

        with patch.object(urllib.request.OpenerDirector, "open", serve_public):
            clip, = feed.public_start()
            self.assertEqual(feed.public_start(), [])
        self.assertTrue(clip["publicRecommendation"])
        self.assertNotIn("digged", clip)
        self.assertNotIn("collected", clip)
        self.assertIs(feed._jar, original)
        self.assertEqual([c.name for c in original], ["account_fixture"])
        self.assertTrue(feed._signed_in)


if __name__ == "__main__":
    unittest.main()
