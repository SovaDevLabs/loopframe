#!/usr/bin/env python3
"""Read public TikTok fixtures; avoid printing personal data or signed URLs."""
from pathlib import Path
import sys
import tempfile
import os

with tempfile.TemporaryDirectory() as data:
    os.environ["XDG_DATA_HOME"] = data
    sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "app" / "qml"))
    import tiktokfeed
    import creator

    guest = tiktokfeed.start()
    assert not guest["authenticated"], "unexpected account in isolated profile"
    assert guest["clips"], guest["error"]
    public = tiktokfeed.open_link("https://www.tiktok.com/@scout2015/video/6718335390845095173")
    assert public["clip"], public["error"]
    author = creator.videos("tiktok")
    assert author["clips"], author["error"]

    for clip in [guest["clips"][0], public["clip"], author["clips"][0]]:
        with tiktokfeed.open_media(clip["source"], headers={"Range":"bytes=0-63"}) as response:
            assert response.read(12)[4:8] == b"ftyp", "expected an MP4 header"
    print("Guest feed:", len(guest["clips"]), "| Creator videos:", len(author["clips"]),
          "| MP4 headers: 3/3")
