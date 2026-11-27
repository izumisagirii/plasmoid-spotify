import QtQuick 2.15
import QtQuick.Layouts 1.15
import org.kde.plasma.plasmoid
import org.kde.kirigami as Kirigami
import Qt5Compat.GraphicalEffects
import org.kde.plasma.core as PlasmaCore

PlasmoidItem {
    id: widget

    Plasmoid.status: PlasmaCore.Types.HiddenStatus
    Plasmoid.backgroundHints: plasmoid.configuration.transparentBackground
        ? PlasmaCore.Types.NoBackground
        : PlasmaCore.Types.DefaultBackground

    Layout.preferredWidth: row.implicitWidth
    Layout.preferredHeight: row.implicitHeight

    readonly property int volumeStep: 2
    property int lyricsRequestId: 0


    /* Lyrics LRC library */
    LyricsLrcLib {
        id: lyricsLrcLib
    }

    /* Spotify player */
    Spotify {
        id: spotify
    }

    /* Signal handlers */
    Connections {
        target: spotify

        function onReadyChanged() {
            Plasmoid.status = spotify.ready ? PlasmaCore.Types.ActiveStatus : PlasmaCore.Types.HiddenStatus
            if (spotify.ready) {
                scheduleLyricsUpdate()
            } else {
                Qt.callLater(clearLyrics)
            }
        }

        function onPositionChanged() {
            if (spotify.ready) {
                updateProgressIndicator()
            }
        }

        function onTrackChanged() {
            scheduleLyricsUpdate()
        }

        function onArtistChanged() {
            scheduleLyricsUpdate()
        }

        function onAlbumChanged() {
            scheduleLyricsUpdate()
        }
    }

    /* Progress bar updater */
    Timer {
        id: timer
        interval: 1000;
        running: spotify && spotify.playing;
        repeat: true
        onTriggered: () => {
            updateProgressIndicator()
        }
    }

    /* Coalesce track/artist/album changes into one lyrics request */
    Timer {
        id: lyricsDebounce
        interval: 350
        repeat: false
        onTriggered: updateLyrics()
    }

    /* Mouse click handling */
    MouseArea {
        z: 100
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton
        cursorShape: spotify && spotify.canRaise ? Qt.PointingHandCursor : Qt.ArrowCursor
        hoverEnabled: true

        onClicked: (mouse) => {
            switch (mouse.button) {
                case Qt.MiddleButton:
                    spotify.togglePlayback()
                    break
                case Qt.LeftButton:
                    if (spotify.canRaise) {
                        spotify.raise()
                    }
                    break
            }
        }

        onWheel: (wheel) => {
            if (wheel.angleDelta.y > 0) {
                spotify.changeVolume(volumeStep / 100, true)
            } else {
                spotify.changeVolume(-volumeStep / 100, true)
            }
        }
    }

    RowLayout {
        id: row
        anchors.fill: parent
        spacing: 0
        clip: true

        LyricsRenderer {
            id: lyricsRenderer
            lyrics: null
            spotify: spotify
            visible: plasmoid.configuration.showLyrics && spotify && spotify.ready && lyrics && lyrics.length > 0
            Layout.fillWidth: true
            centeredLyrics: !plasmoid.configuration.showAlbumCover
                && !plasmoid.configuration.showTitle
                && !plasmoid.configuration.showArtist
        }

        /* Album artwork */
        Item {
            id: artworkArea

            Layout.preferredWidth: parent.height
            Layout.preferredHeight: parent.height
            Layout.rightMargin: 5
            Layout.fillWidth: false
            visible: plasmoid.configuration.showAlbumCover

            AlbumArt {
                id: artwork
                anchors.fill: parent
                source: spotify && spotify.ready ? (spotify.artworkUrl || "") : ""
                active: !!(spotify && spotify.ready && plasmoid.configuration.showAlbumCover)
            }

            /* Border radius */
            layer.enabled: true
            layer.effect: OpacityMask {
                maskSource: Item {
                    width: artworkArea.width
                    height: artworkArea.height
                    Rectangle {
                        anchors.fill: parent
                        radius: 8
                    }
                }
            }

            /* Progress bar */
            Rectangle {
                id: progress
                z: 3
                visible: spotify && spotify.ready

                x: 2
                height: 3
                width: artworkArea.width - 4
                anchors.bottom: parent.bottom
                color: "#282828"

                Rectangle {
                    id: progressIndicator
                    anchors.bottom: parent.bottom
                    height: 2
                    width: 0
                    color: "#1db954"
                }
            }
        }

        /* Song information */
        Item {
            Layout.preferredWidth: column.implicitWidth
            Layout.preferredHeight: column.implicitHeight
            Layout.fillWidth: true
            visible: plasmoid.configuration.showTitle || plasmoid.configuration.showArtist

            ColumnLayout {
                id: column
                anchors.fill: parent
                spacing: 0

                /* Song title */
                Text {
                    id: title
                    wrapMode: Text.NoWrap
                    lineHeightMode: Text.FixedHeight
                    Layout.fillWidth: true
                    Layout.rightMargin: 20

                    color: plasmoid.configuration.useCustomTitleColor ? plasmoid.configuration.titleTextColor : Kirigami.Theme.textColor
                    font.pixelSize: plasmoid.configuration.titleFontSize
                    font.family: plasmoid.configuration.titleFontFamily
                    font.weight: Font.Bold
                    text: spotify && spotify.ready
                        ? truncateText(spotify.track || spotify.identity || "No song playing", plasmoid.configuration.maxTitleArtistLength)
                        : "Spotify"

                    Layout.preferredHeight: title.font.pixelSize + (plasmoid.configuration.showArtist && (!spotify.ready || !!spotify.artist) ? 4 : 8)
                    visible: plasmoid.configuration.showTitle
                }

                /* Artist name */
                Text {
                    id: artist
                    wrapMode: Text.NoWrap
                    lineHeightMode: Text.FixedHeight
                    Layout.fillWidth: true
                    Layout.rightMargin: 20

                    color: plasmoid.configuration.useCustomArtistColor ? plasmoid.configuration.artistTextColor : Kirigami.Theme.textColor
                    font.pixelSize: plasmoid.configuration.artistFontSize
                    font.family: plasmoid.configuration.artistFontFamily
                    text: spotify && spotify.ready
                        ? truncateText(spotify.artist || "", plasmoid.configuration.maxTitleArtistLength)
                        : "No song playing"

                    Layout.preferredHeight: artist.font.pixelSize + 4
                    visible: plasmoid.configuration.showArtist && (!spotify.ready || !!spotify.artist)
                }
            }
        }
    }

    function updateProgressIndicator() {
        if (spotify.ready) {
            progressIndicator.width = Math.min(1, (spotify.getDaemonPosition() / spotify.length)) * progress.width
        }
    }

    function truncateText(text, maxLen) {
        return text && text.length > maxLen
            ? text.slice(0, maxLen - 3) + "..."
            : text;
    }

    function scheduleLyricsUpdate() {
        Qt.callLater(function() {
            lyricsDebounce.restart()
        })
    }

    function clearLyrics() {
        lyricsDebounce.stop()
        lyricsRequestId += 1
        lyricsRenderer.lyrics = null
    }

    /* Lyrics update handler */
    function updateLyrics() {
        lyricsDebounce.stop()
        lyricsRequestId += 1
        const requestId = lyricsRequestId

        if (!spotify || !spotify.ready || !spotify.track || !spotify.artist) {
            lyricsRenderer.lyrics = null
            return
        }

        const track = spotify.track
        const artist = spotify.artist
        const album = spotify.album
        lyricsRenderer.lyrics = null

        lyricsLrcLib.fetchLyrics(track, artist, album, spotify.length / 1_000_000)
            .then(lines => {
                if (requestId !== lyricsRequestId) {
                    return
                }
                if (track !== spotify.track || artist !== spotify.artist || album !== spotify.album) {
                    return
                }
                lyricsRenderer.lyrics = lines
            })
            .catch(error => {
                if (requestId !== lyricsRequestId) {
                    return
                }
                console.warn("Lyrics update failed:", error && (error.statusText || error.status || error))
            })
    }
}
