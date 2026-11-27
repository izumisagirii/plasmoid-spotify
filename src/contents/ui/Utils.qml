import QtQuick 2.15

Item {
    id: root

    property var delayQueue: []

    Timer {
        id: delayTimer
        repeat: false
        onTriggered: {
            if (delayQueue.length === 0) {
                return
            }

            const entry = delayQueue.shift()
            if (delayQueue.length > 0) {
                interval = delayQueue[0].ms
                start()
            }
            entry.resolve()
        }
    }

    function delay(ms) {
        return new Promise(resolve => {
            delayQueue.push({
                ms: Math.max(0, ms),
                resolve: resolve
            })

            if (!delayTimer.running) {
                delayTimer.interval = delayQueue[0].ms
                delayTimer.start()
            }
        })
    }

    function fetch(url, options) {
        options = options || {}

        const requestUrl = String(url)
        const timeout = options.timeout === undefined ? 10000 : options.timeout
        const retries = options.retries === undefined ? 0 : options.retries
        const headers = options.headers || {}

        function request(attempt) {
            return new Promise((resolve, reject) => {
                let xhr = new XMLHttpRequest()
                let timeoutTimer = null
                let settled = false

                function clearTimeoutTimer() {
                    if (timeoutTimer) {
                        timeoutTimer.stop()
                        timeoutTimer.destroy()
                        timeoutTimer = null
                    }
                }

                function finishError(error, retryable) {
                    if (settled) {
                        return
                    }
                    settled = true
                    clearTimeoutTimer()

                    if (retryable && attempt < retries) {
                        const wait = error.retryAfter > 0
                            ? Math.min(10000, error.retryAfter * 1000)
                            : 400 * (attempt + 1)
                        delay(wait).then(() => request(attempt + 1).then(resolve, reject))
                    } else {
                        reject(error)
                    }
                }

                try {
                    xhr.open("GET", requestUrl, true)
                    for (const name in headers) {
                        xhr.setRequestHeader(name, String(headers[name]))
                    }

                    // QML's XMLHttpRequest has no timeout property, so use a
                    // real Timer and abort the request ourselves.
                    timeoutTimer = Qt.createQmlObject(
                        "import QtQuick 2.15; Timer { repeat: false }", root)
                    timeoutTimer.interval = timeout
                    timeoutTimer.triggered.connect(function() {
                        finishError({
                            status: 0,
                            statusText: "timeout",
                            url: requestUrl
                        }, true)
                        xhr.abort()
                    })
                    timeoutTimer.start()
                } catch (error) {
                    clearTimeoutTimer()
                    reject({
                        status: 0,
                        statusText: String(error),
                        url: requestUrl
                    })
                    return
                }

                xhr.onreadystatechange = () => {
                    if (xhr.readyState !== XMLHttpRequest.DONE || settled) {
                        return
                    }

                    if (xhr.status >= 200 && xhr.status < 300) {
                        settled = true
                        clearTimeoutTimer()
                        resolve({
                            status: xhr.status,
                            url: requestUrl,
                            json: () => JSON.parse(xhr.responseText),
                            text: () => xhr.responseText,
                            getResponseHeader: name => xhr.getResponseHeader(name)
                        })
                    } else if (xhr.status === 0) {
                        finishError({
                            status: 0,
                            statusText: xhr.statusText || "network error",
                            url: requestUrl
                        }, true)
                    } else {
                        finishError({
                            status: xhr.status,
                            statusText: xhr.statusText,
                            url: requestUrl,
                            retryAfter: parseRetryAfter(xhr.getResponseHeader("Retry-After"))
                        }, xhr.status === 429 || xhr.status >= 500)
                    }
                }

                xhr.onerror = () => finishError({
                    status: 0,
                    statusText: "network error",
                    url: requestUrl
                }, true)
                xhr.onabort = () => finishError({
                    status: 0,
                    statusText: "aborted",
                    url: requestUrl
                }, true)

                try {
                    xhr.send()
                } catch (error) {
                    finishError({
                        status: 0,
                        statusText: String(error),
                        url: requestUrl
                    }, false)
                }
            })
        }

        return request(0)
    }

    function parseRetryAfter(value) {
        if (!value) {
            return 0
        }

        const seconds = Number(value)
        if (!isNaN(seconds)) {
            return Math.max(0, seconds)
        }

        const timestamp = Date.parse(value)
        if (!isNaN(timestamp)) {
            return Math.max(0, Math.ceil((timestamp - Date.now()) / 1000))
        }

        return 0
    }

    function parseLyrics(text) {
        if (!text) {
            return []
        }

        const result = []
        const lines = String(text).split(/\r?\n/)

        for (let i = 0; i < lines.length; i++) {
            const line = lines[i]
            const timeTags = []
            const timeTag = /\[(\d+):(\d+(?:\.\d+)?)\]/g
            let match = null

            while ((match = timeTag.exec(line)) !== null) {
                timeTags.push({
                    time: parseInt(match[1]) * 60 + parseFloat(match[2])
                })
            }

            if (timeTags.length === 0) {
                continue
            }

            const lyricText = line.replace(/\[(\d+):(\d+(?:\.\d+)?)\]/g, "").trim()
            for (let j = 0; j < timeTags.length; j++) {
                result.push({
                    time: timeTags[j].time,
                    text: lyricText
                })
            }
        }

        result.sort((a, b) => a.time - b.time)
        console.debug("Parsed", result.length, "lines of lyrics")
        return result
    }
}
