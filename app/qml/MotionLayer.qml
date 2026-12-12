import QtQuick 2.15
import Loopframe.Player 1.0

MotionPreview {
    source: parent ? parent.mediaUrl : ""
    running: parent ? parent.animate : false
    crop: parent ? parent.cropVideo : false
}
