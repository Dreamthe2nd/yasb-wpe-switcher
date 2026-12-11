pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import Yasb.Bar
import Yasb.Themes
import "../FrameWallpapers"

// Clickable bar icon that opens the hybrid FrameWallpapers panel.
Item {
    id: button

    required property BarBase bar
    readonly property Theme theme: bar.theme

    property string icon: "burst_mode"
    property int iconSize: theme.bar.iconFont.pixelSize
    property int buttonSize: 30
    property color textColor: theme.colors.text
    property color accentColor: theme.colors.accent
    property color hoverColor: theme.colors.hover
    property font iconFont
    iconFont.family: theme.bar.iconFont.family
    iconFont.weight: theme.bar.iconFont.weight
    iconFont.variableAxes: theme.bar.iconFont.variableAxes

    implicitWidth: buttonSize
    implicitHeight: buttonSize

    Rectangle {
        anchors.centerIn: parent
        width: button.buttonSize
        height: button.buttonSize
        radius: width / 2
        color: hover.hovered ? button.hoverColor : "transparent"
        border.width: hover.hovered ? 1 : 0
        border.color: Qt.alpha(button.accentColor, 0.45)

        Behavior on color {
            ColorAnimation { duration: 140 }
        }
    }

    Text {
        anchors.centerIn: parent
        text: button.icon
        color: hover.hovered ? button.accentColor : button.textColor
        font.family: button.iconFont.family
        font.weight: button.iconFont.weight
        font.variableAxes: button.iconFont.variableAxes
        font.pixelSize: button.iconSize
        scale: hover.hovered ? 1.14 : 1.0

        Behavior on scale {
            NumberAnimation { duration: 180; easing.type: Easing.OutBack }
        }
        Behavior on color {
            ColorAnimation { duration: 140 }
        }
    }

    HoverHandler {
        id: hover
        cursorShape: Qt.PointingHandCursor
    }

    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: WallpapersState.toggle(button.bar.screenName)
    }

    ToolTip.visible: hover.hovered
    ToolTip.delay: 500
    ToolTip.text: qsTr("Wallpapers (Alt+B)")
}
