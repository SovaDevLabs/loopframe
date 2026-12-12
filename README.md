# Loopframe

Loopframe is an unofficial TikTok viewer for Ubuntu Touch 24.04. It uses a Qt Quick interface and the system Media Hub for fullscreen video playback. It was tested on a Redmi Note 8 Pro. The app interface is in Russian.

[Install from OpenStore](https://open-store.io/app/loopframe.sovadev/) · [Документация на русском](README.ru.md)

## What works

- Swipe through the For You feed with automatic pagination, or open a shared TikTok video link.
- Swipe to slide the current video and reveal the next cover. Loopframe prepares up to two videos ahead. The full frame fits by default, with an optional fill mode in the menu. Tap to pause or resume.
- Read comments and replies. Sign in through TikTok's own page to see your posts, liked videos and bookmarks.
- Save links to a local collection. Your login session stays on the device.

The heart and bookmark buttons open the current post in TikTok. Tap the highlighted control on the page, then choose «Проверить» to return and read back your account state. The heart beside a comment or reply opens the same flow for that comment. If TikTok cannot confirm the state, Loopframe reports that result.

The envelope opens TikTok’s messaging page using your existing login. TikTok controls which messaging and streak features it offers on the web for your account. Posting comments remains experimental. Video startup time depends on network speed and the device decoder.

## Build and test

Run this from the repository root in an Ubuntu Touch 24.04 environment with Click installed.

```sh
click build app
```

At runtime Loopframe uses Qt 5 with Qt Multimedia, Qt WebEngine, QtSystemInfo, Lomiri Content Hub and PyOtherSide.

Run the local regression checks with Python 3 and Node.js:

```sh
python3 tests/quality-check.py
node tests/comments-check.js
node --test tests/reactions.test.js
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
