"""Exercise the swipe surface and rendered release animation using PyQt5 5.15."""
import os
import time
from pathlib import Path

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
os.environ.setdefault("QT_QUICK_BACKEND", "software")
from PyQt5.QtCore import QObject, QPoint, Qt, QUrl, pyqtSlot
from PyQt5.QtGui import QGuiApplication
from PyQt5.QtQml import QQmlComponent
from PyQt5.QtQuick import QQuickView
from PyQt5.QtTest import QSignalSpy, QTest


class Units(QObject):
    @pyqtSlot(float, result=float)
    def gu(self, value):
        return 8 * value


app = QGuiApplication([])
view = QQuickView()
units = Units()
view.rootContext().setContextProperty("units", units)
url = QUrl.fromLocalFile(str(Path(__file__).with_suffix(".qml").resolve()))
component = QQmlComponent(view.engine())
component.setData(b'''
import QtQuick 2.15
import "../app/qml" as App
import "../app/qml/FeedQueue.js" as Feed
Item {
    id: stage
    width: 320; height: 640; clip: true
    property var feed: Feed.empty()
    property int moves: 0
    property int taps: 0
    function addOne() { feed = Feed.append(feed, [{id: "1", author: "@one"}]) }
    function addMore() { feed = Feed.append(feed, [{id: "2"}, {id: "3"}, {id: "4"}]) }
    App.SwipeDeck {
        objectName: "deck"; anchors.fill: parent
        currentClip: stage.feed.clips[stage.feed.index] || null
        nextClip: Feed.neighbor(stage.feed, 1, [])
        previousClip: Feed.neighbor(stage.feed, -1, [])
        onTapped: stage.taps++
        onStepRequested: function(step, clip) {
            stage.feed = Feed.move(stage.feed, step, clip, [])
            stage.moves++
        }
    }
}
''', url)
stage = component.create()
assert stage, [error.toString() for error in component.errors()]
view.setContent(url, component, stage)
deck = stage.findChild(QObject, "deck")
view.show()
QTest.qWait(40)


def press(y):
    QTest.mousePress(view, Qt.LeftButton, Qt.NoModifier, QPoint(160, y))


def move(y):
    QTest.mouseMove(view, QPoint(160, y), 1)


def release(y):
    QTest.mouseRelease(view, Qt.LeftButton, Qt.NoModifier, QPoint(160, y), 1)


def rendered_edge():
    # YAnimator updates the scene graph, not the GUI thread's position property.
    capture = stage.grabToImage()
    assert QSignalSpy(capture.ready).wait(500)
    image = capture.image()
    return next((y for y in range(image.height()) if image.pixelColor(10, y).red() > 125), -1)


# Empty queue responds physically and springs back without inventing a post.
press(420)
move(413)
assert deck.property("offset") == -7
assert 631 <= rendered_edge() <= 634
release(413)
QTest.qWait(250)
assert deck.property("offset") == 0 and stage.property("moves") == 0

# A single post can replay while both its image and video are unavailable.
stage.addOne()
QTest.qWait(20)
press(430)
for y in [426, 402, 355, 310]:
    move(y)
    assert deck.property("offset") == y - 430
edge = rendered_edge()
assert 518 <= edge <= 522
release(310)
positions = []
deadline = time.monotonic() + 0.4
while stage.property("moves") == 0 and time.monotonic() < deadline:
    positions.append(rendered_edge())
    QTest.qWait(4)
assert any(0 < y < edge - 5 for y in positions), positions
assert stage.property("moves") == 1 and deck.property("currentKey") == "1"

# Three quick releases, each interrupting the previous animation, commit once each.
stage.addMore()
for _ in range(3):
    press(420)
    move(150)
    release(150)
    QTest.qWait(12)
QTest.qWait(230)
assert stage.property("moves") == 4 and deck.property("currentKey") == "4"
press(150)
move(415)
release(415)
QTest.qWait(230)
assert stage.property("moves") == 5 and deck.property("currentKey") == "3"
press(280)
release(280)
assert stage.property("taps") == 1
print("Passed first drag event, rendered travel, empty queue, one-post replay, rapid swipes, reverse and tap.")
view.setSource(QUrl())
