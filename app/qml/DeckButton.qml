import QtQuick 2.15
import QtQuick.Controls 2.15
import Lomiri.Components 1.3 as Lomiri

Button {
    id: button
    property bool highlightedAction: false
    property bool compact: false
    implicitHeight: units.gu(6)
    implicitWidth: Math.ceil(Math.max(units.gu(6), measure.advanceWidth + units.gu(3.2)))
    TextMetrics {
        id: measure
        font: caption.font
        text: button.text
    }
    leftPadding: units.gu(0.65)
    rightPadding: units.gu(0.65)
    padding: units.gu(0.7)
    contentItem: Text {
        id: caption
        text: button.text
        font.pixelSize: units.gu(button.compact ? 1.75 : 2)
        font.weight: Font.DemiBold
        textFormat: Text.PlainText
        elide: Text.ElideRight
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        color: button.highlightedAction ? "#17231c" : "#f4f6ed"
    }
    opacity: enabled ? 1 : 0.4
    background: Rectangle {
        radius: units.gu(1.7)
        color: button.down ? "#65816b" : button.highlightedAction ? "#d4efa6" : "#2c3831"
        border.width: button.activeFocus ? units.dp(2) : 0
        border.color: "#9bb793"
    }
}
