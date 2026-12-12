import QtQuick 2.15
import QtQuick.Controls 2.15
import Lomiri.Components 1.3 as Lomiri

Button {
    id: button
    property string symbol
    property bool selected: false
    implicitWidth: units.gu(6)
    implicitHeight: implicitWidth
    leftPadding: 0
    rightPadding: 0
    topPadding: 0
    bottomPadding: 0
    opacity: enabled ? 1 : 0.55
    Accessible.name: text
    background: Rectangle {
        radius: height / 2
        color: button.down ? "#c5323937" : button.selected ? "#daf1ac" : "#820c120f"
        border.width: button.activeFocus ? units.dp(1) : 0
        border.color: "#eaf5df"
    }
    contentItem: Item {
        Lomiri.Icon {
            anchors.centerIn: parent
            width: Math.min(parent.width, parent.height) * 0.52
            height: width
            name: button.symbol
            color: button.selected && !button.down ? "#21321d" : "white"
        }
    }
}
