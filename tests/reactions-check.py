#!/usr/bin/env python3
"""Exercise the native reaction requests with a mocked account and no network."""
import io
import sys
import unittest
import urllib.parse
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "app" / "qml"))
import reactions


CLIP = "6718335390845095173"
URL = "https://www.tiktok.com/@viewer/video/" + CLIP
COMMENT = "6718335390845095100"


class ReactionsTest(unittest.TestCase):
    def setUp(self):
        def replace(target, **kwargs):
            manager = patch(target, **kwargs)
            self.addCleanup(manager.stop)
            return manager.start()
        self.load = replace("tiktokfeed._load_profile", return_value=True)
        self.detail = replace("reactions._detail", return_value=(
            {"user": {"uid": "1234567"}, "csrfToken": "fixture"}, {"author": {"secUid": "author"}}))
        self.post = replace("reactions._post", return_value=0)
        self.read = replace("reactions._readback", return_value={"value": True})

    def test_confirmed_changes(self):
        for kind in ("like", "bookmark"):
            for desired in (False, True):
                with self.subTest(kind=kind, desired=desired):
                    self.post.reset_mock()
                    self.read.return_value = {"value": desired}
                    result = reactions.set_reaction(CLIP, URL, kind, desired)
                    self.assertTrue(result["confirmed"])
                    self.assertEqual(self.post.call_count, 1)
                    self.assertEqual(self.post.call_args.args[1:4], (CLIP, kind, desired))
                    self.assertIs(result["value"], desired)

    def test_exact_reply_only(self):
        with patch("tiktokcomments.page", return_value={"rows": [
                {"id": COMMENT, "liked": False, "likes": 2}]}) as read:
            self.read.return_value = {"value": True, "likes": 3}
            result = reactions.set_reaction(CLIP, URL, "comment", True, COMMENT, "20", "123")
            self.assertTrue(result["confirmed"])
            self.assertEqual(result["likes"], 3)
            read.assert_called_once_with(CLIP, "20", "123")
            self.post.assert_called_once()
            self.assertEqual(self.post.call_args.args[4], COMMENT)
            self.post.reset_mock()
            reactions.set_reaction(CLIP, URL, "comment", True, "12345678901")
            self.post.assert_not_called()

    def test_refusal_timeout_and_uncommitted_receipt(self):
        for code, error, actual in ((8, None, False), (8, None, True), (0, None, False),
                                   (None, TimeoutError(), False), (None, ValueError(), None)):
            with self.subTest(code=code, actual=actual):
                self.post.reset_mock()
                self.post.return_value = code
                self.post.side_effect = error
                self.read.return_value = {"value": actual}
                state = reactions.set_reaction(CLIP, URL, "like", True)
                self.assertFalse(state["confirmed"])
                self.assertIs(state["value"], actual)
                self.assertEqual(self.post.call_count, 1)

    def test_missing_receipt_with_independent_state(self):
        self.post.side_effect = TimeoutError()
        self.read.return_value = {"value": True}
        result = reactions.set_reaction(CLIP, URL, "bookmark", True)
        self.assertTrue(result["confirmed"])
        self.assertEqual(self.post.call_count, 1)

    def test_guest_missing_csrf_and_invalid_input(self):
        with patch("tiktokfeed._session_confirmed", return_value=False):
            self.detail.return_value = ({"csrfToken": "fixture"}, {})
            reactions.set_reaction(CLIP, URL, "like", True)
            self.detail.return_value = ({"user": {"uid": "1234567"}}, {})
            reactions.set_reaction(CLIP, URL, "bookmark", True)
        for url in (None, "https://elsewhere.test", URL + "00"):
            reactions.set_reaction(CLIP, url, "like", True)
        reactions.set_reaction(CLIP, URL, "comment", True, "bad")
        reactions.set_reaction(CLIP, URL, "invalid", True)
        reactions.set_reaction(CLIP, URL, "like", "true")
        self.post.assert_not_called()


class ProtocolTest(unittest.TestCase):
    def test_post_method_arguments_and_direction(self):
        cases = {
            "like": ("/api/commit/item/digg/", "aweme_id", CLIP, "type", "1", "0"),
            "bookmark": ("/api/item/collect/", "itemId", CLIP, "action", "1", "2"),
            "comment": ("/api/comment/digg/", "cid", COMMENT, "digg_type", "1", "2"),
        }
        with patch("urllib.request.build_opener") as build:
            opener = build.return_value
            for kind, (path, target, target_id, direction, add, remove) in cases.items():
                for desired in (True, False):
                    with self.subTest(kind=kind, desired=desired):
                        opener.open.return_value = io.BytesIO(b'{"status_code":0}')
                        code = reactions._post(URL, CLIP, kind, desired, COMMENT, {"csrfToken": "fixture"},
                                               {"author": {"secUid": "author"}})
                        self.assertEqual(code, 0)
                        request = opener.open.call_args.args[0]
                        address = urllib.parse.urlsplit(request.full_url)
                        query = urllib.parse.parse_qs(address.query)
                        self.assertEqual((request.method, request.data, address.hostname), ("POST", b"", "www.tiktok.com"))
                        self.assertEqual(address.path, path)
                        self.assertEqual(query[target], [target_id])
                        self.assertEqual(query[direction], [add if desired else remove])
                        self.assertEqual(dict(request.header_items()).get("Tt-csrf-token"), "fixture")
                        if kind == "comment":
                            self.assertEqual(query["aweme_id"], [CLIP])
                        if kind == "bookmark":
                            self.assertEqual(query["secUid"], ["author"])

    def test_partial_or_filtered_list_is_inconclusive(self):
        for more, filtered in ((True, 0), (False, 1)):
            with patch("profilevideos.page", return_value={"clips": [], "hasMore": more, "filtered": filtered}):
                self.assertIsNone(reactions._membership(CLIP, "like"))
        with patch("profilevideos.page", return_value={"clips": [], "hasMore": False, "filtered": 0}):
            self.assertFalse(reactions._membership(CLIP, "bookmark"))
        with patch("profilevideos.page", return_value={"clips": [{"id": CLIP}], "hasMore": True}):
            self.assertTrue(reactions._membership(CLIP, "bookmark"))


if __name__ == "__main__":
    unittest.main()
