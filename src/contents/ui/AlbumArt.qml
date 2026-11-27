import QtQuick 2.15
import org.kde.kirigami as Kirigami

Item {
    id: root

    property string source: ""
    property bool active: false
    property url fallbackSource: Qt.resolvedUrl("../assets/icon.svg")

    readonly property string normalizedSource: normalizeSource(source)
    readonly property bool hasSource: normalizedSource.length > 0
    readonly property bool showingPlaceholder: active && (!hasSource || loading || cover.status !== Image.Ready)

    property string pendingLoadUrl: ""
    property int attempt: 0
    property bool loading: false
    property bool failed: false
    property int requestId: 0

    readonly property int maxRetries: 3
    readonly property int loadTimeout: 20000

    Image {
        id: cover
        anchors.fill: parent
        z: 1
        opacity: root.active && !root.failed && status === Image.Ready ? 1 : 0
        asynchronous: true
        cache: true
        sourceSize.width: 512
        sourceSize.height: 512
        mipmap: true
        fillMode: Image.PreserveAspectFit

        onStatusChanged: root.handleStatus()
        onProgressChanged: root.handleProgress()
    }

    Image {
        id: fallback
        anchors.fill: parent
        z: 1
        visible: !root.active
        source: root.fallbackSource
        asynchronous: true
        cache: true
        fillMode: Image.PreserveAspectFit
    }

    Rectangle {
        id: placeholder
        anchors.fill: parent
        z: 2
        radius: 8
        color: Kirigami.Theme.backgroundColor
        border.width: 1
        border.color: Qt.rgba(1, 1, 1, 0.12)
        visible: root.showingPlaceholder

        Kirigami.Icon {
            anchors.centerIn: parent
            width: Math.min(parent.width, parent.height) * 0.5
            height: width
            source: "view-media-track"
            color: Kirigami.Theme.textColor
            opacity: 0.8
        }
    }

    Timer {
        id: retryTimer
        repeat: false
        onTriggered: root.loadAttempt(root.requestId)
    }

    Timer {
        id: watchdog
        interval: root.loadTimeout
        repeat: false
        onTriggered: {
            if (root.loading && cover.status === Image.Loading) {
                root.handleFailure()
            }
        }
    }

    onSourceChanged: scheduleLoad()
    onActiveChanged: {
        if (active) {
            scheduleLoad()
        } else {
            reset()
        }
    }
    Component.onCompleted: scheduleLoad()

    function normalizeSource(value) {
        if (value === undefined || value === null) {
            return ""
        }

        const text = String(value).trim()
        if (text.length === 0) {
            return ""
        }

        // Upgrade known Spotify image CDNs to HTTPS. Do not upgrade arbitrary
        // HTTP URLs: an HTTP-only server would stall waiting for a TLS reply.
        if (/^http:\/\//i.test(text)) {
            const host = text.slice(7).split("/")[0].split(":")[0].toLowerCase()
            if (host.endsWith(".scdn.co") || host.endsWith(".spotifycdn.com")) {
                return "https://" + text.slice(7)
            }
        }

        return text
    }

    function isRemote(url) {
        return /^https?:\/\//i.test(String(url))
    }

    function urlsMatch(a, b) {
        if (!a || !b) {
            return false
        }

        const first = String(a)
        const second = String(b)
        return first === second || first.split("#")[0] === second.split("#")[0]
    }

    function candidateForAttempt(value, normalized) {
        const original = source === undefined || source === null ? "" : String(source).trim()

        if (value === 0) {
            return normalized
        }

        // Only retry over plain HTTP when the player itself supplied an HTTP URL.
        if (value === 1 && /^http:\/\//i.test(original) && original !== normalized) {
            return original
        }

        return normalized + (normalized.indexOf("#") >= 0 ? "&" : "#") + "retry=" + value
    }

    function scheduleLoad() {
        retryTimer.stop()
        watchdog.stop()

        // Read source directly: binding update order relative to
        // onSourceChanged is not guaranteed.
        const normalized = normalizeSource(source)

        if (!active || normalized.length === 0) {
            reset()
            return
        }

        if (loading && urlsMatch(normalized, pendingLoadUrl)) {
            return
        }

        requestId += 1
        pendingLoadUrl = ""
        attempt = 0
        loading = true
        failed = false
        loadAttempt(requestId)
    }

    function loadAttempt(id) {
        const normalized = normalizeSource(source)
        if (!loading || id !== requestId || !active || normalized.length === 0) {
            return
        }

        retryTimer.stop()
        const loadUrl = candidateForAttempt(attempt, normalized)
        pendingLoadUrl = loadUrl
        cover.source = ""

        Qt.callLater(function() {
            if (id !== requestId) {
                return
            }

            cover.source = loadUrl
            if (loading && cover.status === Image.Loading && isRemote(loadUrl)) {
                watchdog.restart()
            }
        })
    }

    function handleStatus() {
        if (cover.status === Image.Ready) {
            if (!urlsMatch(cover.source, pendingLoadUrl)) {
                return
            }

            loading = false
            failed = false
            attempt = 0
            pendingLoadUrl = ""
            retryTimer.stop()
            watchdog.stop()
        } else if (cover.status === Image.Error) {
            if (!urlsMatch(cover.source, pendingLoadUrl)) {
                return
            }
            handleFailure()
        }
    }

    function handleProgress() {
        if (!loading || !isRemote(pendingLoadUrl)) {
            return
        }

        if (cover.progress > 0 && cover.progress < 1) {
            watchdog.restart()
        }
    }

    function handleFailure() {
        watchdog.stop()

        if (!loading || pendingLoadUrl.length === 0) {
            return
        }

        if (attempt < maxRetries && isRemote(pendingLoadUrl)) {
            attempt += 1
            loading = true
            retryTimer.interval = Math.min(4000, 1000 * Math.pow(2, attempt - 1))
            retryTimer.start()
            return
        }

        finishFailure()
    }

    function finishFailure() {
        retryTimer.stop()
        watchdog.stop()
        loading = false
        failed = true
        attempt = 0
        pendingLoadUrl = ""
        cover.source = ""
        console.warn("AlbumArt: failed to load artwork from", normalizedSource)
    }

    function reset() {
        requestId += 1
        retryTimer.stop()
        watchdog.stop()
        loading = false
        failed = false
        attempt = 0
        pendingLoadUrl = ""
        cover.source = ""
    }
}
