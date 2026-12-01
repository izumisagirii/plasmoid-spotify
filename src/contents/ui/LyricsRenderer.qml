import QtQuick 2.15
import QtQuick.Layouts 1.15
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasmoid
import Qt5Compat.GraphicalEffects

Text {
    id: textElement
    Layout.fillWidth: true
    Layout.preferredHeight: parent.height
    Layout.rightMargin: 15
    Layout.leftMargin: 15
    wrapMode: Text.NoWrap
    horizontalAlignment: centeredLyrics ? Text.AlignHCenter : Text.AlignRight
    Layout.alignment: centeredLyrics ? Qt.AlignHCenter | Qt.AlignVCenter : Qt.AlignLeft
    textFormat: Text.RichText

    text: "Lyrics"
    color: plasmoid.configuration.useCustomLyricsColor ? plasmoid.configuration.lyricsTextColor : Kirigami.Theme.textColor
    font.pixelSize: plasmoid.configuration.lyricsFontSize
    font.family: plasmoid.configuration.lyricsFontFamily
    lineHeightMode: Text.FixedHeight
    lineHeight: font.pixelSize + font.pixelSize * 0.2

    property var lyrics: null
    property var spotify: null
    property var transitionDuration: 1000
    property var lineCount: 0
    property var renderedLineIndex: -1
    property var renderedHighlighted: false
    property bool centeredLyrics: false
    property real targetY: NaN

    function darkenColor(hexColor, factor) {
        // factor 0.0 = black, 1.0 = original color
        if (typeof hexColor !== "string") {
            return "gray";
        }

        let hex = hexColor.trim().replace("#", "");
        if (hex.length === 8) {
            hex = hex.substring(2);
        }
        if (hex.length === 3) {
            hex = hex[0] + hex[0] + hex[1] + hex[1] + hex[2] + hex[2];
        }
        if (!/^[0-9a-f]{6}$/i.test(hex)) {
            return "gray";
        }

        let r = Math.round(parseInt(hex.substring(0, 2), 16) * factor);
        let g = Math.round(parseInt(hex.substring(2, 4), 16) * factor);
        let b = Math.round(parseInt(hex.substring(4, 6), 16) * factor);
        r = Math.min(255, Math.max(0, r));
        g = Math.min(255, Math.max(0, g));
        b = Math.min(255, Math.max(0, b));
        return "#" + r.toString(16).padStart(2, "0") + g.toString(16).padStart(2, "0") + b.toString(16).padStart(2, "0");
    }

    function escapeHtml(value) {
        return String(value === undefined || value === null ? "" : value)
            .replace(/&/g, "&amp;")
            .replace(/</g, "&lt;")
            .replace(/>/g, "&gt;")
            .replace(/"/g, "&quot;");
    }

    Connections {
        target: plasmoid.configuration
        function onUseCustomLyricsColorChanged() { updateText() }
        function onLyricsTextColorChanged() { updateText() }
        function onHighlightCurrentLineChanged() { updateText() }
    }

    onLyricsChanged: {
        animation.stop()
        updateText()
        updateTargetPosition(false)
    }

    Timer {
        interval: 250
        running: spotify && spotify.ready && spotify.playing && lyrics !== null
        repeat: true
        onTriggered: {
            updateTargetPosition()
        }
    }

    NumberAnimation on y {
        id: animation
        duration: transitionDuration
        easing.type: Easing.InOutQuad
    }

    function updateText() {
        let builder = "";
        let lines = 0;
        let currentLineIndex = getCurrentLineIndex();
        let highlight = plasmoid.configuration.highlightCurrentLine;
        let useCustomColor = plasmoid.configuration.useCustomLyricsColor;
        let unhighlightedColor = useCustomColor
            ? darkenColor(plasmoid.configuration.lyricsTextColor, 0.45)
            : "gray";

        if (lyrics !== null && lyrics) {
            lyrics.forEach((line, i) => {
                const lineText = escapeHtml(line.text);
                if (i === currentLineIndex || !highlight) {
                    builder += lineText;
                } else {
                    builder += `<span style="color:${unhighlightedColor}">${lineText}</span>`;
                }

                if (i < lyrics.length - 1) {
                    builder += "<br/>";
                }
                lines++;
            });
        }

        lineCount = lines;
        textElement.text = builder;
        renderedLineIndex = currentLineIndex;
        renderedHighlighted = highlight;
    }

    function updateTargetPosition(animated = true) {
        if (canUpdateText()) {
            updateText();
        }

        if (textElement.parent === null || lineCount === 0) {
            animation.stop();
            targetY = NaN;
            if (textElement.parent !== null) {
                y = textElement.parent.height / 2 - textElement.lineHeight / 2;
            }
            return;
        }

        const target = calculateTargetY();

        if (!animated) {
            animation.stop();
            y = target;
            targetY = target;
            return;
        }

        // Restarting the animation every timer tick would make it run only the
        // first part of its easing curve and lag behind the current line.
        if (Math.abs(target - targetY) < 0.01) {
            if (animation.running || Math.abs(y - target) < 0.5) {
                return;
            }
        }

        animation.stop();
        animation.from = y;
        animation.to = target;
        animation.start();
        targetY = target;
    }

    function canUpdateText() {
        let highlight = plasmoid.configuration.highlightCurrentLine;
        if (renderedHighlighted !== highlight) {
            return true;
        }

        let currentLineIndex = getCurrentLineIndex();
        if (renderedLineIndex === currentLineIndex) {
            return false;
        }

        return highlight;
    }

    function getCurrentLineIndex(offset = 0) {
        if (!spotify || !spotify.ready || lyrics === null || lyrics.length === 0) {
            return -1;
        }

        let position = spotify.getDaemonPosition() / 1_000_000 + offset;
        let target = -1;
        for (let i = 0; i < lyrics.length; i++) {
            if (lyrics[i].time <= position) {
                target = i;
            } else {
                break;
            }
        }
        return target;
    }

    function calculateTargetY() {
        let currentLineIndex = getCurrentLineIndex(transitionDuration / 1000 / 2);
        if (!(currentLineIndex >= 0 && lineCount > 0)) {
            return textElement.parent.height / 2 - textElement.lineHeight / 2;
        }

        // Fix for - Lyrics scroll too fast #2
        if (plasmoid.configuration.alternativeLineHeightCalculation) {
            let offsetY = 0;
            let lineHeight = textElement.lineCount > 0
                ? textElement.contentHeight / textElement.lineCount
                : textElement.lineHeight;
            if (lyrics !== null && currentLineIndex >= 0) {
                offsetY = lineHeight * (currentLineIndex + 1);
            }
            return textElement.parent.height / 2 - offsetY + lineHeight / 2 - 3;
        }

        let lineHeight = textElement.lineHeight;
        let visibleLines = Math.floor(textElement.height / lineHeight);
        let targetLineInView = Math.floor(visibleLines / 2);

        let targetLineIndex = currentLineIndex - targetLineInView + plasmoid.configuration.currentLineOffset;
        return -targetLineIndex * lineHeight;
    }

}
