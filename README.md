# Loopframe

Loopframe is an unofficial TikTok viewer for Ubuntu Touch 24.04. It uses a Qt Quick interface and Qt Multimedia for fullscreen video playback. The Redmi Note 8 Pro uses Media Hub. The Ubuntu Touch PDK on Mac uses the GStreamer backend and prefers H.264 playback. The app interface is in Russian.

[Install from OpenStore](https://open-store.io/app/loopframe.sovadev/) · [Документация на русском](README.ru.md)

## What works

- Swipe through the For You feed or open a shared TikTok video link. If the next batch is late, you can keep swiping through earlier videos. New recommendations take priority as they arrive. If personal recommendations are slow at startup, the app can show a separate public feed labelled «Общая лента».
- Swipe to slide the current video and reveal the next cover. Loopframe prepares up to two videos ahead. The full frame fits by default, with an optional fill mode in the menu. Tap to pause or resume.
- Read comments and replies. Sign in through TikTok's own page to see your posts, liked videos and bookmarks.
- Save links to a local collection. Your login session stays on the device.

**Account reactions are experimental.** The player’s native heart and bookmark buttons send a request from the signed-in account and then read back the state from TikTok. In a live test, TikTok did not save either change. The same limitation may affect comment likes. Existing liked videos and bookmarks are available from the profile. To keep a link on the device, use the local collection in the menu.

The envelope opens TikTok’s messaging page using your existing login. TikTok controls which messaging and streak features it offers on the web for your account. Posting comments remains experimental. Video startup time depends on network speed and the device decoder.

## Build and test

Run this from the repository root in an Ubuntu Touch 24.04 environment with Click installed.

```sh
click build app
```

For a mainline Ubuntu Touch PDK session using GStreamer, set `QT_MULTIMEDIA_PREFERRED_PLUGINS=gstreamermediaplayer` in the app launch environment. The launcher then selects the GStreamer playback path.

At runtime Loopframe uses Qt 5 with Qt Multimedia, Qt WebEngine, QtSystemInfo, Lomiri Content Hub and PyOtherSide.

Run the local regression checks with Python 3 and Node.js:

```sh
node tests/feed-queue.test.js
python3 tests/feed-fallback-check.py
python3 tests/quality-check.py
node tests/comments-check.js
python3 tests/reactions-check.py
```

On an unlocked Redmi Note 8 Pro with Loopframe in the foreground, the following tools capture the native player and check playback through real touchscreen swipes. Substitute your device's SSH address.

```sh
python3 tools/capture.py phablet@redmi.local screen.png
python3 tools/check-viewer.py phablet@redmi.local qa --count 14
```

## Source layout

- [app/qml](app/qml) contains the Qt Quick interface, the native player and Python modules for TikTok data and media caching.
- [tests](tests) covers reaction and comment handling, rendition selection and media caching.
- [tools](tools) contains the screenshot and device playback checks.

When opening an issue, include the device model, Ubuntu Touch version and steps to reproduce it. Remove session cookies, signed media URLs and personal account data from any logs. Pull requests are welcome.

## License

Loopframe is available under the [MIT License](LICENSE).
