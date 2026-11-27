import QtQuick 2.15

Item {
    id: root

    Utils {
        id: utils
    }

    readonly property string endpoint: "https://lrclib.net"
    readonly property string urlGet: endpoint + "/api/get"
    readonly property string urlSearch: endpoint + "/api/search"
    readonly property string clientHeader: "SpotifyPlasmoid/1.2.4 (https://github.com/izumisagirii/plasmoid-spotify)"
    readonly property int requestTimeout: 8000
    readonly property int requestRetries: 1
    readonly property int negativeTtl: 10 * 60 * 1000
    readonly property int cacheLimit: 100

    property var cache: ({})
    property var negativeCache: ({})
    property var cacheOrder: []

    function fetchLyrics(trackName, artistName, albumName, durationSeconds) {
        const track = cleanText(trackName)
        const artist = cleanText(artistName)
        const album = cleanText(albumName)

        if (!track || !artist) {
            return Promise.resolve(null)
        }

        const key = cacheKey(track, artist, album)
        if (Object.prototype.hasOwnProperty.call(cache, key)) {
            return Promise.resolve(cache[key])
        }

        const failedAt = negativeCache[key]
        if (failedAt && Date.now() - failedAt < negativeTtl) {
            return Promise.resolve(null)
        }

        const duration = Number(durationSeconds) || 0

        return resolveLyrics(track, artist, album, duration)
            .then(lines => {
                if (lines && lines.length > 0) {
                    storeCache(key, lines)
                    return lines
                }

                storeNegative(key)
                return null
            })
            .catch(error => {
                console.warn("Lyrics request failed for", track, "-", artist, ":",
                    error && (error.statusText || error.status || error))
                return null
            })
    }

    function resolveLyrics(track, artist, album, duration) {
        return requestGet(track, artist, album, duration)
            .then(record => {
                const lines = linesFromRecord(record)
                if (lines) {
                    return lines
                }
                return searchLyrics(track, artist, album, duration)
            })
    }

    function requestGet(track, artist, album, duration) {
        let url = urlGet
            + "?track_name=" + encodeURIComponent(track)
            + "&artist_name=" + encodeURIComponent(artist)

        if (album) {
            url += "&album_name=" + encodeURIComponent(album)
        }
        if (duration >= 1 && duration <= 3600) {
            url += "&duration=" + Math.round(duration)
        }

        return requestJson(url).catch(error => {
            // A missing exact match is normal; fall through to search.
            if (error && (error.status === 404 || error.status === 400)) {
                return null
            }
            throw error
        })
    }

    function searchLyrics(track, artist, album, duration) {
        return searchStructured(track, artist, album)
            .then(results => {
                const first = selectLines(results, track, artist, album, duration)
                if (first) {
                    return first
                }

                return utils.delay(250)
                    .then(() => searchQuery(track + " " + artist))
                    .then(resultsByArtist => {
                        const second = selectLines(resultsByArtist, track, artist, album, duration)
                        if (second) {
                            return second
                        }

                        return utils.delay(250)
                            .then(() => searchQuery(track))
                            .then(resultsByTrack => selectLines(resultsByTrack, track, artist, album, duration))
                    })
            })
    }

    function searchStructured(track, artist, album) {
        let url = urlSearch
            + "?track_name=" + encodeURIComponent(track)
            + "&artist_name=" + encodeURIComponent(artist)

        if (album) {
            url += "&album_name=" + encodeURIComponent(album)
        }

        return requestJson(url)
    }

    function searchQuery(query) {
        return requestJson(urlSearch + "?q=" + encodeURIComponent(query))
    }

    function requestJson(url) {
        return utils.fetch(url, {
            timeout: requestTimeout,
            retries: requestRetries,
            headers: {
                "Accept": "application/json",
                "X-User-Agent": clientHeader
            }
        }).then(response => response.json())
    }

    function linesFromRecord(record) {
        if (!record || record.instrumental || !record.syncedLyrics) {
            return null
        }

        const lines = utils.parseLyrics(record.syncedLyrics)
        return lines.length > 0 ? lines : null
    }

    function selectLines(results, track, artist, album, duration) {
        if (!Array.isArray(results) || results.length === 0) {
            return null
        }

        let best = null
        let bestScore = -1

        for (let i = 0; i < results.length; i++) {
            const item = results[i]
            if (!item || item.instrumental || !item.syncedLyrics) {
                continue
            }
            if (!artistMatches(item.artistName, artist)) {
                continue
            }

            let score = 0
            if (trackMatches(item.trackName, track)) {
                score += 20
            }
            if (albumMatches(item.albumName, album)) {
                score += 5
            }
            if (duration > 0 && item.duration > 0) {
                const difference = Math.abs(item.duration - duration)
                if (difference <= 2) {
                    score += 20
                } else if (difference <= 5) {
                    score += 10
                } else if (difference <= 15) {
                    score += 5
                }
            }

            if (score > bestScore) {
                best = item
                bestScore = score
            }
        }

        if (!best) {
            return null
        }

        const lines = utils.parseLyrics(best.syncedLyrics)
        return lines.length > 0 ? lines : null
    }

    function artistMatches(candidate, expected) {
        const first = normalizeText(candidate)
        const second = normalizeText(expected)
        return first.length > 0 && second.length > 0
            && (first === second || first.indexOf(second) >= 0 || second.indexOf(first) >= 0)
    }

    function trackMatches(candidate, expected) {
        const first = normalizeText(candidate)
        const second = normalizeText(expected)
        return first.length > 0 && second.length > 0
            && (first === second || first.indexOf(second) >= 0 || second.indexOf(first) >= 0)
    }

    function albumMatches(candidate, expected) {
        const first = normalizeText(candidate)
        const second = normalizeText(expected)
        return first.length > 0 && second.length > 0
            && (first === second || first.indexOf(second) >= 0 || second.indexOf(first) >= 0)
    }

    function normalizeText(value) {
        return String(value === undefined || value === null ? "" : value)
            .toLowerCase()
            .replace(/[\s\-_,.;:!?()\[\]{}'"&\/\\]+/g, "")
    }

    function cleanText(value) {
        return value === undefined || value === null ? "" : String(value).trim()
    }

    function cacheKey(track, artist, album) {
        return [track, artist, album].map(value => value.toLowerCase()).join("\u0000")
    }

    function storeCache(key, lines) {
        if (cache[key] === undefined) {
            cacheOrder.push(key)
        }

        cache[key] = lines
        while (cacheOrder.length > cacheLimit) {
            const oldest = cacheOrder.shift()
            delete cache[oldest]
        }
    }

    function storeNegative(key) {
        negativeCache[key] = Date.now()
        const keys = Object.keys(negativeCache)
        if (keys.length > cacheLimit) {
            delete negativeCache[keys[0]]
        }
    }
}
