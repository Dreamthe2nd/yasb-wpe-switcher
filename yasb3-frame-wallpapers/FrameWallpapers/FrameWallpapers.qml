pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Effects
import QtQuick.Shapes
import Yasb
import Yasb.Bar
import Yasb.Themes
import "../FrameWelcome"
import "../FrameWallpapers"

// Your wallpapers as a grid in a panel that grows down out of a top bar, opened with a hotkey on the screen under the
// pointer: pictures from folders, or a Wallpaper Engine playlist. Picking one sets it on that screen;
// FrameWallpaperSync then recolours the theme from Windows' wallpaper. The first card picks one at random, the current
// one is marked. It takes no room on the bar. Click a card, or use the arrows and Enter; Escape or the hotkey closes it.
Item {
    id: wallpapers

    required property BarBase bar
    readonly property Theme theme: bar.theme

    property string hotkey: "alt+b"
    // Where the wallpapers come from: "folders" (pictures), "wallpaperengine", or "auto" for Wallpaper Engine when it
    // is installed and folders otherwise
    property string source: ThemeSettings.wallpaperSource
    // folders: the folders to show; defaults to %USERPROFILE%/Pictures/Wallpapers
    property list<string> folders: [((Environment.value("USERPROFILE") || "").replace(/\\/g, "/") + "/Pictures/Wallpapers")]
    // folders: transition before a wallpaper is set: circle, slide_top, diamond, split or "" for none
    property string animation: "circle"
    // wallpaperengine: where it is installed, and the playlist to show ("" = all WPE + static wallpapers)
    property string engine: "C:/Program Files (x86)/Steam/steamapps/common/wallpaper_engine"
    property string playlist: ""
    property string staticDir: (Environment.value("USERPROFILE") || "").replace(/\\/g, "/") + "/Pictures/Wallpapers"
    property string listScript: decodeURIComponent(Qt.resolvedUrl("wallpaper-engine.ps1").toString().replace("file:///", ""))
    // Wallpaper Engine numbers monitors in Windows' order, which is the order Qt lists the screens in
    readonly property int monitor: {
        const screens = Qt.application.screens;
        for (let i = 0; i < screens.length; i++)
            if (screens[i].name === screenName)
                return i;
        return 0;
    }
    // Match bar's screen against Qt's primary screen (rather than assuming monitor === 0),
    // and optionally allow recolouring from any monitor.
    property bool recolourAllMonitors: false
    readonly property bool isPrimaryScreen: Qt.application.screens.length === 0
        || screenName === Qt.application.screens[0].name
    // Whether Wallpaper Engine listed any wallpapers
    property bool engineFound: false
    readonly property bool engineMode: source === "wallpaperengine" || (source === "auto" && engineFound)

    Component.onCompleted: {
        WallpapersState.register(screenName, wallpapers);
        if (source !== "folders") listing.run();
    }
    // [{ title, preview, project, folder }] for both sources, and for Wallpaper Engine the folder of what each monitor
    // shows ({ Monitor0: folder })
    property var engineItems: []
    readonly property var items: engineMode ? engineItems
        : library.images.map(image => ({ title: image.name, preview: image.path, folder: image.path }))
    property var selected: ({})
    property real visibleCards: 5.5
    property int cardWidth: 168
    property int cardHeight: 270
    property int skewOffset: 28
    property int cardSpacing: -14
    // The curves where the panel meets the bar, its bottom corners and the space around its contents
    property real fillet: 18
    property real cornerRadius: 24
    property real padding: 16
    property int spatialDuration: 450
    property list<real> spatialCurve: [0.38, 1.21, 0.22, 1, 1, 1]
    property int fadeDuration: 220
    property color panelColor: bar.color
    property color textColor: theme.colors.text
    property color secondaryColor: theme.colors.textSecondary
    property color placeholderColor: theme.colors.backgroundSecondary
    property color selectedColor: theme.colors.accent
    property color hoverColor: theme.colors.hover
    property font nameFont
    nameFont.family: theme.popup.font.family
    nameFont.pixelSize: 12
    property font iconFont
    iconFont.family: theme.popup.iconFont.family

    readonly property int cellWidth: cardWidth + cardSpacing
    readonly property int cellHeight: cardHeight + 30
    readonly property string screenName: bar.screenName
    property int current: -1

    implicitWidth: 0
    implicitHeight: 0

    function toggle() {
        if (panel.visible && !exit.running)
            close();
        else
            open();
    }

    function open() {
        exit.stop();
        panel.framesUntilHidden = 0;
        if (source !== "folders")
            listing.run();
        if (!engineMode)
            library.refresh();
        panel.place();
        panel.show();
        panel.raise();
        panel.requestActivate();
        grid.forceActiveFocus();
        enter.restart();
    }

    function close() {
        if (!panel.visible || exit.running)
            return;
        enter.stop();
        exit.restart();
    }

    // Card 0 is the random pick, the wallpapers follow it
    function pick(index: int) {
        if (items.length === 0)
            return;
        if (!engineMode) {
            if (index === 0)
                library.setRandomWallpaper();
            else
                library.setWallpaper(items[index - 1].preview);
            close();
            return;
        }
        const choice = index === 0 ? Math.floor(Math.random() * items.length) : index - 1;
        const picked = items[choice];
        if (picked.type === "static") {
            apply.command = ["powershell.exe", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass",
                "-File", listScript, "-Action", "close", "-Engine", engine, "-Monitor", String(monitor)];
            apply.run();
            library.setWallpaper(picked.preview);
            selected = Object.assign({}, selected, { ["Monitor" + monitor]: picked.folder });
            readCurrent();
            close();
            return;
        }
        apply.command = ["powershell.exe", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass",
            "-File", listScript, "-Action", "open", "-Engine", engine, "-File", picked.project, "-Monitor", String(monitor)];
        apply.run();
        if (isPrimaryScreen || recolourAllMonitors) {
            recolour.command = ["powershell.exe", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass",
                "-File", themeScript, "-Image", picked.preview];
            recolour.run();
        }
        selected = Object.assign({}, selected, { ["Monitor" + monitor]: picked.folder });
        readCurrent();
        close();
    }

    function readCurrent() {
        if (engineMode) {
            const folder = selected["Monitor" + monitor] ?? "";
            current = items.findIndex(item => item.folder === folder);
        } else {
            current = library.currentIndex(screenName);
        }
        grid.currentIndex = current >= 0 ? current + 1 : 0;
        grid.positionViewAtIndex(grid.currentIndex, ListView.Center);
    }

    // Every screen's bar has the picker; the hotkey opens the one under the pointer
    Hotkey {
        keys: wallpapers.hotkey
        screen: "cursor"
        onActivated: wallpapers.toggle()
    }

    WallpaperLibrary {
        id: library

        folders: wallpapers.folders
        animation: wallpapers.animation
        onImagesChanged: if (!wallpapers.engineMode) wallpapers.readCurrent()
        onCurrentChanged: if (!wallpapers.engineMode) wallpapers.readCurrent()
    }

    // Lists the wallpapers and what each monitor shows, each time the panel opens
    Process {
        id: listing

        command: ["powershell.exe", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File",
            wallpapers.listScript, "-Action", "list", "-Engine", wallpapers.engine, "-Playlist", wallpapers.playlist,
            "-StaticDir", wallpapers.staticDir]
        onFinished: {
            try {
                const result = JSON.parse(String(output));
                wallpapers.engineItems = result.items ?? [];
                wallpapers.engineFound = wallpapers.engineItems.length > 0;
                wallpapers.selected = result.selected ?? {};
                wallpapers.readCurrent();
            } catch (error) {
                console.warn("Reading Wallpaper Engine's wallpapers failed:", error);
            }
        }
        onFailed: console.warn("Listing Wallpaper Engine's wallpapers failed:", error)
    }

    Process {
        id: apply

        onFailed: console.warn("Setting the wallpaper failed:", error)
    }

    // Recolours the theme from the picked wallpaper's preview right away
    property string themeScript: decodeURIComponent(Qt.resolvedUrl("../../matugen/apply.ps1").toString().replace("file:///", ""))

    Process {
        id: recolour

        onFailed: console.warn("Recolouring from the preview failed:", error)
    }

    component Card: Item {
        id: card

        required property int index
        readonly property bool random: index === 0
        readonly property var image: random ? null : wallpapers.items[index - 1]
        readonly property bool isCurrent: index - 1 === wallpapers.current && !random
        readonly property bool highlighted: ListView.isCurrentItem || cardHover.hovered
        readonly property int skew: wallpapers.skewOffset

        function slantPath(w: real, h: real, s: real): string {
            return `M ${s} 0 L ${w} 0 L ${w - s} ${h} L 0 ${h} Z`;
        }

        width: wallpapers.cellWidth
        height: wallpapers.cellHeight
        z: card.highlighted ? 20 : (card.isCurrent ? 10 : 1)

        Item {
            id: frame

            x: 0
            y: 6
            width: wallpapers.cardWidth
            height: wallpapers.cardHeight
            scale: card.highlighted ? 1.04 : 1.0
            transformOrigin: Item.Center

            Behavior on scale {
                NumberAnimation { duration: 160; easing.type: Easing.OutCubic }
            }

            Shape {
                anchors.fill: parent
                preferredRendererType: Shape.CurveRenderer

                ShapePath {
                    fillColor: wallpapers.placeholderColor
                    strokeWidth: -1
                    PathSvg { path: card.slantPath(frame.width, frame.height, card.skew) }
                }
            }

            // Wallpaper Engine's preview or static image
            Image {
                id: picture

                readonly property string preview: card.random ? (wallpapers.items[0]?.preview ?? "")
                    : (card.image?.preview ?? "")

                anchors.fill: parent
                visible: false
                source: preview ? "file:///" + preview : ""
                sourceSize: Qt.size(Math.round(frame.width * Screen.devicePixelRatio), Math.round(frame.height * Screen.devicePixelRatio))
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
            }

            // Slanted parallelogram mask
            Item {
                id: mask

                anchors.fill: parent
                visible: false
                layer.enabled: true

                Shape {
                    anchors.fill: parent
                    preferredRendererType: Shape.CurveRenderer

                    ShapePath {
                        fillColor: "#ffffff"
                        strokeWidth: -1
                        PathSvg { path: card.slantPath(frame.width, frame.height, card.skew) }
                    }
                }
            }

            MultiEffect {
                anchors.fill: parent
                source: picture
                visible: picture.status === Image.Ready
                maskEnabled: true
                maskSource: mask
                saturation: card.random ? -0.6 : 0
                brightness: card.random ? -0.25 : 0
            }

            // Subtle bottom gradient scrim inside slanted mask for readable title
            Item {
                id: scrimContainer
                anchors.fill: parent
                visible: false
                layer.enabled: true

                Rectangle {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    height: 64
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: "transparent" }
                        GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, 0.78) }
                    }
                }
            }

            MultiEffect {
                anchors.fill: parent
                source: scrimContainer
                maskEnabled: true
                maskSource: mask
            }

            Text {
                visible: card.random
                anchors.centerIn: parent
                text: "shuffle"
                color: "#ffffff"
                font.family: wallpapers.iconFont.family
                font.pixelSize: 28
            }

            Text {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.leftMargin: 12
                anchors.rightMargin: card.skew + 10
                anchors.bottomMargin: 10
                text: card.random ? qsTr("Random") : (card.image?.title ?? "")
                elide: Text.ElideRight
                color: "#ffffff"
                font.family: wallpapers.nameFont.family
                font.pixelSize: wallpapers.nameFont.pixelSize
                font.weight: card.isCurrent || card.random ? 600 : 500
            }

            // Slanted outline border
            Shape {
                anchors.fill: parent
                preferredRendererType: Shape.CurveRenderer

                ShapePath {
                    fillColor: "transparent"
                    strokeWidth: card.isCurrent || card.highlighted ? 2 : 1
                    strokeColor: card.isCurrent ? wallpapers.selectedColor
                        : card.highlighted ? wallpapers.theme.colors.border
                        : Qt.alpha(wallpapers.theme.colors.border, 0.25)
                    PathSvg { path: card.slantPath(frame.width, frame.height, card.skew) }
                }
            }

            Rectangle {
                visible: card.isCurrent
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.topMargin: 10
                anchors.rightMargin: 10
                width: 22
                height: 22
                radius: 11
                color: wallpapers.selectedColor

                Text {
                    anchors.centerIn: parent
                    text: "check"
                    color: wallpapers.theme.colors.textOnAccent
                    font.family: wallpapers.iconFont.family
                    font.pixelSize: 12
                }
            }
        }

        HoverHandler {
            id: cardHover

            cursorShape: Qt.PointingHandCursor
        }

        TapHandler {
            onTapped: {
                card.ListView.view.currentIndex = card.index;
                wallpapers.pick(card.index);
            }
        }
    }

    Window {
        id: panel

        property real reveal: 0
        property real contentsShown: 0
        property int framesUntilHidden: 0
        readonly property real gridHeight: wallpapers.cellHeight
        readonly property real targetDepth: gridHeight + 2 * wallpapers.padding
        readonly property real shownDepth: Math.max(0, targetDepth * reveal)
        readonly property real start: wallpapers.fillet
        readonly property real length: Math.round(wallpapers.visibleCards * wallpapers.cellWidth + wallpapers.skewOffset + 2 * wallpapers.padding)

        // Centered on the screen, standing on the bottom bar, tall enough for the panel's overshoot
        function place() {
            const origin = wallpapers.bar.mapToGlobal(0, 0);
            width = length + 2 * wallpapers.fillet;
            height = Math.ceil(targetDepth * 1.15);
            x = Math.round(origin.x + (wallpapers.bar.width - width) / 2);
            y = Math.round(origin.y) - height + 1;
        }

        function point(along: real, across: real): string {
            return `${along} ${height - across}`;
        }

        function arc(radius: real, sweep: int, along: real, across: real): string {
            return `A ${radius} ${radius} 0 0 ${sweep} ${point(along, across)}`;
        }

        // The panel with a curve into the bar at each end; a shallow panel is a rounded mound hanging from the bar
        function outline(): string {
            const d = shownDepth, s = start, l = length;
            if (d <= 0 || l <= 0)
                return "";
            const f = wallpapers.fillet;
            const c = Math.min(wallpapers.cornerRadius, l / 2);
            const reach = f + c;
            const run = d >= reach ? reach : Math.sqrt(reach * reach - (reach - d) * (reach - d));
            const meetAlong = run * f / reach;
            const meetAcross = f + (d - c - f) * f / reach;
            const first = s + c, last = s + l - c;
            const path = [`M ${point(first - run, 0)}`];
            if (d >= reach)
                path.push(arc(f, 0, s, f), `L ${point(s, d - c)}`);
            else
                path.push(arc(f, 0, first - run + meetAlong, meetAcross));
            path.push(arc(c, 1, first, d), `L ${point(last, d)}`);
            if (d >= reach)
                path.push(arc(c, 1, s + l, d - c), `L ${point(s + l, f)}`);
            else
                path.push(arc(c, 1, last + run - meetAlong, meetAcross));
            path.push(arc(f, 0, last + run, 0), "Z");
            return path.join(" ");
        }

        onActiveChanged: {
            if (!active && visible)
                wallpapers.close();
        }
        onAfterAnimating: {
            if (framesUntilHidden === 0)
                return;
            if (--framesUntilHidden === 0) {
                hide();
                reveal = 0;
                contentsShown = 0;
            } else {
                update();
            }
        }

        transientParent: null
        flags: Qt.Tool | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint | Qt.NoDropShadowWindowHint
        color: "transparent"
        title: "Frame Wallpapers"

        ParallelAnimation {
            id: enter

            NumberAnimation {
                target: panel
                property: "reveal"
                to: 1
                duration: wallpapers.spatialDuration
                easing.type: Easing.BezierSpline
                easing.bezierCurve: wallpapers.spatialCurve
            }
            NumberAnimation {
                target: panel
                property: "contentsShown"
                to: 1
                duration: wallpapers.fadeDuration
                easing.type: Easing.OutCubic
            }
        }

        ParallelAnimation {
            id: exit

            NumberAnimation {
                target: panel
                property: "reveal"
                to: 0
                duration: wallpapers.spatialDuration * 0.7
                easing.type: Easing.InCubic
            }
            NumberAnimation {
                target: panel
                property: "contentsShown"
                to: 0
                duration: wallpapers.fadeDuration * 0.7
                easing.type: Easing.InCubic
            }
            onFinished: {
                panel.framesUntilHidden = 2;
                panel.update();
            }
        }

        // A press beside the panel closes it
        MouseArea {
            anchors.fill: parent
            onPressed: mouse => {
                if (!body.contains(mapToItem(body, mouse.x, mouse.y)))
                    wallpapers.close();
            }
        }

        Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer

            ShapePath {
                fillColor: wallpapers.panelColor
                strokeWidth: -1

                PathSvg {
                    path: panel.outline()
                }
            }
        }

        // The panel's body; the strip sits at its top so it rises smoothly up out of the bottom bar
        Item {
            id: body

            x: panel.start
            y: panel.height - height
            width: panel.length
            height: panel.shownDepth
            clip: true

            ListView {
                id: grid

                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: wallpapers.padding
                height: panel.gridHeight
                opacity: panel.contentsShown
                clip: true
                orientation: ListView.Horizontal
                flickableDirection: Flickable.HorizontalFlick
                spacing: 0
                leftMargin: 4
                rightMargin: wallpapers.skewOffset + 8
                cacheBuffer: wallpapers.cellWidth * 8
                boundsBehavior: Flickable.StopAtBounds
                keyNavigationEnabled: true
                highlightFollowsCurrentItem: false
                highlightRangeMode: ListView.NoHighlightRange
                model: wallpapers.items.length + 1
                delegate: Card {}
                ScrollBar.horizontal: ScrollBar {
                    policy: ScrollBar.AsNeeded
                }

                Keys.onLeftPressed: {
                    if (currentIndex > 0) {
                        scrollAnim.stop();
                        currentIndex--;
                        positionViewAtIndex(currentIndex, ListView.Contain);
                    }
                }
                Keys.onRightPressed: {
                    if (currentIndex < count - 1) {
                        scrollAnim.stop();
                        currentIndex++;
                        positionViewAtIndex(currentIndex, ListView.Contain);
                    }
                }
                Keys.onPressed: event => {
                    if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
                        wallpapers.pick(currentIndex);
                    else if (event.key === Qt.Key_Escape)
                        wallpapers.close();
                    else
                        return;
                    event.accepted = true;
                }
            }

            NumberAnimation {
                id: scrollAnim
                target: grid
                property: "contentX"
                duration: 150
                easing.type: Easing.OutCubic
            }

            // Captures mouse wheel & touchpad scroll without blocking card clicks/hovers
            MouseArea {
                anchors.fill: grid
                z: 50
                acceptedButtons: Qt.NoButton
                onWheel: wheel => {
                    const hasPixel = wheel.pixelDelta.x !== 0 || wheel.pixelDelta.y !== 0;
                    let step = 0;
                    if (hasPixel) {
                        const raw = wheel.pixelDelta.x !== 0 ? wheel.pixelDelta.x : wheel.pixelDelta.y;
                        step = -Math.max(-320, Math.min(320, raw * 1.3));
                    } else {
                        const delta = wheel.angleDelta.y !== 0 ? wheel.angleDelta.y : wheel.angleDelta.x;
                        if (delta === 0)
                            return;
                        step = -(delta / 120) * wallpapers.cellWidth * 1.6;
                    }
                    grid.cancelFlick();
                    const minX = grid.originX;
                    const maxX = minX + Math.max(0, grid.contentWidth - grid.width);
                    const base = scrollAnim.running ? scrollAnim.to : grid.contentX;
                    const target = Math.max(minX, Math.min(maxX, base + step));
                    scrollAnim.stop();
                    scrollAnim.from = grid.contentX;
                    scrollAnim.to = target;
                    scrollAnim.start();
                    wheel.accepted = true;
                }
            }
        }
    }
}
