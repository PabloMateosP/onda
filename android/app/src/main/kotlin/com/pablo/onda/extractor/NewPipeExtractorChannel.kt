package com.pablo.onda.extractor

import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.schabi.newpipe.extractor.Image
import org.schabi.newpipe.extractor.NewPipe
import org.schabi.newpipe.extractor.ServiceList
import org.schabi.newpipe.extractor.downloader.Downloader
import org.schabi.newpipe.extractor.downloader.Request
import org.schabi.newpipe.extractor.downloader.Response
import org.schabi.newpipe.extractor.exceptions.ReCaptchaException
import org.schabi.newpipe.extractor.stream.AudioStream
import org.schabi.newpipe.extractor.stream.StreamInfoItem
import org.schabi.newpipe.extractor.playlist.PlaylistInfoItem
import org.schabi.newpipe.extractor.stream.StreamType
import java.io.File
import java.io.FileOutputStream
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import java.util.zip.GZIPInputStream

private typealias SearchItemMap = Map<String, Any>
private typealias SearchItemList = List<SearchItemMap>

class NewPipeExtractorChannel(
    private val channel: MethodChannel,
) : MethodChannel.MethodCallHandler {

    private val mainHandler = Handler(Looper.getMainLooper())
    private val downloadExecutor = Executors.newSingleThreadExecutor()
    private val queryExecutor = Executors.newFixedThreadPool(2)
    private val isBusy = AtomicBoolean(false)
    private val cancelled = AtomicBoolean(false)

    init {
        synchronized(initLock) {
            if (!initialized) {
                NewPipe.init(SimpleDownloader())
                initialized = true
            }
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "search" -> {
                val query = call.argument<String>("query")?.trim().orEmpty()
                val musicOnly = call.argument<Boolean>("musicOnly") ?: true
                val limit = (call.argument<Int>("limit") ?: 20).coerceIn(1, 30)

                if (query.isEmpty()) {
                    result.error("INVALID_ARGS", "La búsqueda no puede estar vacía.", null)
                    return
                }

                queryExecutor.execute {
                    try {
                        val items = executeSearch(query, musicOnly, limit)
                        mainHandler.post { result.success(items) }
                    } catch (_: ReCaptchaException) {
                        mainHandler.post {
                            result.error(
                                "RECAPTCHA",
                                "YouTube solicitó verificación (captcha). Inténtalo de nuevo en unos minutos.",
                                null,
                            )
                        }
                    } catch (e: Exception) {
                        val detail = e.message ?: e.javaClass.simpleName
                        mainHandler.post { result.error("SEARCH_ERROR", detail, null) }
                    }
                }
            }

            "searchPlaylists" -> {
                val query = call.argument<String>("query")?.trim().orEmpty()
                val limit = (call.argument<Int>("limit") ?: 15).coerceIn(1, 30)

                if (query.isEmpty()) {
                    result.error("INVALID_ARGS", "La búsqueda no puede estar vacía.", null)
                    return
                }

                queryExecutor.execute {
                    try {
                        val items = executeSearchPlaylists(query, limit)
                        mainHandler.post { result.success(items) }
                    } catch (_: ReCaptchaException) {
                        mainHandler.post {
                            result.error(
                                "RECAPTCHA",
                                "YouTube solicitó verificación (captcha). Inténtalo de nuevo en unos minutos.",
                                null,
                            )
                        }
                    } catch (e: Exception) {
                        val detail = e.message ?: e.javaClass.simpleName
                        mainHandler.post { result.error("PLAYLIST_SEARCH_ERROR", detail, null) }
                    }
                }
            }

            "getSuggestions" -> {
                val query = call.argument<String>("query")?.trim().orEmpty()
                val limit = (call.argument<Int>("limit") ?: 8).coerceIn(1, 15)

                if (query.isEmpty()) {
                    result.success(emptyList<String>())
                    return
                }

                queryExecutor.execute {
                    val suggestions = runCatching {
                        executeGetSuggestions(query, limit)
                    }.getOrDefault(emptyList())
                    mainHandler.post { result.success(suggestions) }
                }
            }

            "resolveAudioStream" -> {
                val url = call.argument<String>("url")?.trim().orEmpty()
                val preferredCodec = call.argument<String>("preferredCodec")?.trim().orEmpty()

                if (url.isEmpty()) {
                    result.error("INVALID_ARGS", "Falta la URL de YouTube.", null)
                    return
                }

                queryExecutor.execute {
                    try {
                        val payload = executeResolveAudioStream(url, preferredCodec)
                        mainHandler.post { result.success(payload) }
                    } catch (_: ReCaptchaException) {
                        mainHandler.post {
                            result.error(
                                "RECAPTCHA",
                                "YouTube solicitó verificación (captcha). Inténtalo de nuevo en unos minutos.",
                                null,
                            )
                        }
                    } catch (e: Exception) {
                        val detail = e.message ?: e.javaClass.simpleName
                        mainHandler.post { result.error("RESOLVE_ERROR", detail, null) }
                    }
                }
            }

            "fetchPlaylist" -> {
                val url = call.argument<String>("url")?.trim().orEmpty()
                val maxItems = (call.argument<Int>("maxItems") ?: 300).coerceIn(1, 500)

                if (url.isEmpty()) {
                    result.error("INVALID_ARGS", "Falta la URL de la playlist.", null)
                    return
                }

                queryExecutor.execute {
                    try {
                        val payload = executeFetchPlaylist(url, maxItems)
                        mainHandler.post { result.success(payload) }
                    } catch (_: ReCaptchaException) {
                        mainHandler.post {
                            result.error(
                                "RECAPTCHA",
                                "YouTube solicitó verificación (captcha). Inténtalo de nuevo en unos minutos.",
                                null,
                            )
                        }
                    } catch (e: Exception) {
                        val detail = e.message ?: e.javaClass.simpleName
                        mainHandler.post { result.error("PLAYLIST_ERROR", detail, null) }
                    }
                }
            }

            "downloadBestAudio" -> {
                val url = call.argument<String>("url")?.trim().orEmpty()
                val destDirPath = call.argument<String>("destDir")?.trim().orEmpty()
                val videoId = call.argument<String>("videoId")?.trim().orEmpty()
                val clearDir = call.argument<Boolean>("clearDir") ?: false

                if (url.isEmpty() || destDirPath.isEmpty() || videoId.isEmpty()) {
                    result.error("INVALID_ARGS", "Faltan url, destDir o videoId.", null)
                    return
                }
                if (!isBusy.compareAndSet(false, true)) {
                    result.error("BUSY", "Ya hay una descarga en curso.", null)
                    return
                }

                cancelled.set(false)
                downloadExecutor.execute {
                    try {
                        val payload = executeDownload(url, destDirPath, videoId, clearDir)
                        mainHandler.post { result.success(payload) }
                    } catch (e: Exception) {
                        val code = if (cancelled.get() || e.message == "CANCELLED") {
                            "CANCELLED"
                        } else {
                            "EXTRACTOR_ERROR"
                        }
                        val detail = e.message ?: e.javaClass.simpleName
                        mainHandler.post { result.error(code, detail, null) }
                    } finally {
                        isBusy.set(false)
                    }
                }
            }

            "cancelDownload" -> {
                cancelled.set(true)
                result.success(true)
            }

            else -> result.notImplemented()
        }
    }

    fun dispose() {
        cancelled.set(true)
        downloadExecutor.shutdownNow()
        queryExecutor.shutdownNow()
    }

    private fun executeSearch(
        query: String,
        musicOnly: Boolean,
        limit: Int,
    ): SearchItemList {
        val filter = if (musicOnly) "music_songs" else "videos"
        val extractor = ServiceList.YouTube.getSearchExtractor(query, listOf(filter), "")
        extractor.fetchPage()

        val page = extractor.initialPage
        val results = mutableListOf<SearchItemMap>()

        for (item in page.items) {
            if (item !is StreamInfoItem) continue
            if (
                item.streamType == StreamType.LIVE_STREAM ||
                item.streamType == StreamType.AUDIO_LIVE_STREAM
            ) {
                continue
            }
            if (item.url.isBlank() || item.duration < 0L) continue

            results.add(
                mapOf(
                    "url" to item.url,
                    "title" to item.name.ifBlank { "Sin título" },
                    "artist" to item.uploaderName.orEmpty().ifBlank { "Desconocido" },
                    "durationSeconds" to item.duration,
                    "thumbnailUrl" to pickBestThumbnail(item.thumbnails),
                ),
            )
            if (results.size >= limit) break
        }

        if (musicOnly && results.isEmpty()) {
            return executeSearch(query, musicOnly = false, limit = limit)
        }

        return results
    }

    private fun executeSearchPlaylists(
        query: String,
        limit: Int,
    ): SearchItemList {
        val extractor = ServiceList.YouTube.getSearchExtractor(query, listOf("playlists"), "")
        extractor.fetchPage()

        val results = mutableListOf<SearchItemMap>()
        for (item in extractor.initialPage.items) {
            if (item !is PlaylistInfoItem) continue
            if (item.url.isBlank()) continue

            results.add(
                mapOf(
                    "playlistId" to extractPlaylistId(item.url),
                    "url" to item.url,
                    "title" to item.name.ifBlank { "Playlist sin título" },
                    "uploader" to item.uploaderName.orEmpty().ifBlank { "Desconocido" },
                    "streamCount" to item.streamCount,
                    "thumbnailUrl" to pickBestThumbnail(item.thumbnails),
                ),
            )
            if (results.size >= limit) break
        }
        return results
    }

    private fun executeGetSuggestions(
        query: String,
        limit: Int,
    ): List<String> {
        val extractor = ServiceList.YouTube.getSuggestionExtractor() ?: return emptyList()
        return extractor.suggestionList(query)
            .asSequence()
            .map { it.trim() }
            .filter { it.isNotEmpty() }
            .distinct()
            .take(limit)
            .toList()
    }

    private fun extractPlaylistId(url: String): String {
        val match = Regex("[?&]list=([A-Za-z0-9_-]+)").find(url)
        return match?.groupValues?.get(1) ?: url
    }

    private fun executeFetchPlaylist(
        url: String,
        maxItems: Int,
    ): SearchItemMap {
        val extractor = ServiceList.YouTube.getPlaylistExtractor(url)
        extractor.fetchPage()

        val playlistId = extractor.id.ifBlank { url }
        val title = extractor.name.ifBlank { "Playlist de YouTube" }
        val uploader = runCatching { extractor.uploaderName.orEmpty() }
            .getOrDefault("")
            .ifBlank { "Desconocido" }
        val thumbnailUrl = runCatching { pickBestThumbnail(extractor.thumbnails) }
            .getOrDefault("")
        val streamCount = runCatching { extractor.streamCount }.getOrDefault(-1L)

        val seenUrls = mutableSetOf<String>()
        val items = mutableListOf<SearchItemMap>()
        var page = extractor.initialPage
        var pagesRead = 0
        val maxPages = 10

        while (pagesRead < maxPages) {
            pagesRead++
            for (item in page.items) {
                if (item !is StreamInfoItem) continue
                if (
                    item.streamType == StreamType.LIVE_STREAM ||
                    item.streamType == StreamType.AUDIO_LIVE_STREAM
                ) {
                    continue
                }
                if (item.url.isBlank() || item.duration < 0L) continue
                if (!seenUrls.add(item.url)) continue

                items.add(
                    mapOf(
                        "videoId" to extractVideoId(item.url),
                        "url" to item.url,
                        "title" to item.name.ifBlank { "Sin título" },
                        "artist" to item.uploaderName.orEmpty().ifBlank { "Desconocido" },
                        "durationSeconds" to item.duration,
                        "thumbnailUrl" to pickBestThumbnail(item.thumbnails),
                    ),
                )
                if (items.size >= maxItems) break
            }

            if (items.size >= maxItems) break
            val nextPage = page.nextPage
            if (!page.hasNextPage() || nextPage == null) break
            page = extractor.getPage(nextPage)
        }

        return mapOf(
            "playlistId" to playlistId,
            "title" to title,
            "uploader" to uploader,
            "thumbnailUrl" to thumbnailUrl,
            "streamCount" to streamCount,
            "items" to items,
        )
    }

    private fun extractVideoId(url: String): String {
        val vMatch = Regex("[?&]v=([A-Za-z0-9_-]{6,})").find(url)
        if (vMatch != null) return vMatch.groupValues[1]
        val shortMatch = Regex("youtu\\.be/([A-Za-z0-9_-]{6,})").find(url)
        if (shortMatch != null) return shortMatch.groupValues[1]
        val shortsMatch = Regex("/shorts/([A-Za-z0-9_-]{6,})").find(url)
        if (shortsMatch != null) return shortsMatch.groupValues[1]
        return url
    }

    private fun executeResolveAudioStream(
        url: String,
        preferredCodec: String,
    ): SearchItemMap {
        val extractor = ServiceList.YouTube.getStreamExtractor(url)
        extractor.fetchPage()

        val videoId = extractor.id.ifBlank { url }
        val title = extractor.name.ifBlank { videoId }
        val artist = extractor.uploaderName.ifBlank { "Desconocido" }
        val durationMs = if (extractor.length > 0L) extractor.length * 1000L else 0L

        val candidates = extractor.audioStreams.filter { it.isUrl && it.content.isNotBlank() }
        if (candidates.isEmpty()) {
            throw IllegalStateException("NewPipe no encontró streams directos de solo audio.")
        }

        val bestStream = chooseBestAudioStream(candidates, preferredCodec)
        val (codec, ext, bitrateKbps) = extractStreamMeta(bestStream)

        return mapOf(
            "videoId" to videoId,
            "title" to title,
            "artist" to artist,
            "durationMs" to durationMs,
            "streamUrl" to bestStream.content,
            "codec" to codec,
            "bitrateKbps" to bitrateKbps,
            "ext" to ext,
            "thumbnailUrl" to pickBestThumbnail(extractor.thumbnails),
            "engine" to "NewPipeExtractor",
        )
    }

    private fun executeDownload(
        url: String,
        destDirPath: String,
        videoId: String,
        clearDir: Boolean,
    ): SearchItemMap {
        emitLog("NewPipe: consultando página $url...")
        val extractor = ServiceList.YouTube.getStreamExtractor(url)
        extractor.fetchPage()

        checkCancelled()

        val title = extractor.name.ifBlank { videoId }
        val artist = extractor.uploaderName.ifBlank { "Desconocido" }
        val durationMs = if (extractor.length > 0) extractor.length * 1000L else 0L
        emitLog("NewPipe metadatos: \"$title\" — $artist (${durationMs / 1000}s)")

        val candidates = extractor.audioStreams.filter { it.isUrl && it.content.isNotBlank() }
        if (candidates.isEmpty()) {
            throw IllegalStateException("NewPipe no encontró streams directos de solo audio.")
        }

        val bestStream = chooseBestAudioStream(candidates, "opus")
        val (codec, ext, bitrateKbps) = extractStreamMeta(bestStream)

        emitLog(
            "Stream elegido: codec=$codec, bitrate=${bitrateKbps} kbps, formato=.$ext " +
                "(de ${candidates.size} candidatos)",
        )

        val destDir = File(destDirPath)
        if (!destDir.exists() && !destDir.mkdirs()) {
            throw IllegalStateException("No se pudo crear el directorio: $destDirPath")
        }

        if (clearDir) {
            destDir.listFiles()?.forEach { file ->
                if (file.isFile) file.delete()
            }
        }

        val partFile = File(destDir, "$videoId.part")
        val targetFile = File(destDir, "$videoId.$ext")

        val receivedBytes = downloadStreamToFile(bestStream.content, partFile)
        if (receivedBytes <= 0L) {
            partFile.delete()
            throw IllegalStateException("El stream devolvió 0 bytes.")
        }

        if (targetFile.exists()) {
            targetFile.delete()
        }
        if (!partFile.renameTo(targetFile)) {
            partFile.delete()
            throw IllegalStateException("No se pudo renombrar ${partFile.name} a${targetFile.name}.")
        }

        return mapOf(
            "title" to title,
            "artist" to artist,
            "durationMs" to durationMs,
            "localPath" to targetFile.absolutePath,
            "codec" to codec,
            "bitrateKbps" to bitrateKbps,
            "fileSizeBytes" to receivedBytes,
            "ext" to ext,
            "engine" to "NewPipeExtractor",
        )
    }

    private fun chooseBestAudioStream(
        candidates: List<AudioStream>,
        preferredCodec: String,
    ): AudioStream {
        val preferM4a = preferredCodec.contains("m4a", ignoreCase = true) ||
            preferredCodec.contains("aac", ignoreCase = true)

        return candidates.maxWithOrNull(
            compareBy<AudioStream>(
                { stream ->
                    val isOpus = stream.format?.suffix == "webm" ||
                        stream.codec?.contains("opus", ignoreCase = true) == true
                    val isM4a = stream.format?.suffix == "m4a" ||
                        stream.codec?.contains("mp4a", ignoreCase = true) == true ||
                        stream.codec?.contains("aac", ignoreCase = true) == true
                    val matchesPref = if (preferM4a) isM4a else isOpus
                    if (matchesPref && stream.averageBitrate >= 96) 1 else 0
                },
                { it.averageBitrate },
            ),
        ) ?: throw IllegalStateException("No se pudo seleccionar el mejor stream de audio.")
    }

    private fun extractStreamMeta(stream: AudioStream): Triple<String, String, Int> {
        val codec = stream.codec?.ifBlank { null }
            ?: stream.format?.mimeType
            ?: "desconocido"
        val rawSuffix = stream.format?.suffix?.lowercase()?.replace(Regex("[^a-z0-9]"), "")
        val ext = when {
            !rawSuffix.isNullOrBlank() -> rawSuffix
            codec.contains("opus", ignoreCase = true) -> "webm"
            else -> "m4a"
        }
        val bitrateKbps = if (stream.averageBitrate > 0) stream.averageBitrate else 0
        return Triple(codec, ext, bitrateKbps)
    }

    private fun pickBestThumbnail(images: List<Image>): String {
        val valid = images.filter { it.url.isNotBlank() }
        if (valid.isEmpty()) return ""
        val sized = valid.filter { it.width > 0 && it.height > 0 }
        if (sized.isEmpty()) return valid.last().url
        val preferred = sized.filter { it.width <= 1280 }
        val pool = preferred.ifEmpty { sized }
        return pool.maxByOrNull { it.width.toLong() * it.height.toLong() }?.url
            ?: valid.last().url
    }

    @Suppress("DEPRECATION")
    private fun downloadStreamToFile(streamUrl: String, partFile: File): Long {
        val chunkSize = 1024L * 1024L
        var downloaded = 0L
        var totalBytes = -1L
        var lastEmitMs = 0L
        val buffer = ByteArray(16 * 1024)

        val fos = FileOutputStream(partFile, false)
        try {
            while (true) {
                checkCancelled()

                val rangeEnd = downloaded + chunkSize - 1L
                val conn = (URL(streamUrl).openConnection() as HttpURLConnection).apply {
                    requestMethod = "GET"
                    connectTimeout = 15_000
                    readTimeout = 30_000
                    instanceFollowRedirects = true
                    setRequestProperty("User-Agent", DEFAULT_USER_AGENT)
                    setRequestProperty("Accept", "*/*")
                    setRequestProperty("Range", "bytes=$downloaded-$rangeEnd")
                }

                try {
                    val code = conn.responseCode
                    if (code == HttpURLConnection.HTTP_PARTIAL) {
                        val contentRange = conn.getHeaderField("Content-Range")
                        if (!contentRange.isNullOrBlank() && contentRange.contains("/")) {
                            val totalStr = contentRange.substringAfter("/").trim()
                            if (totalStr != "*") {
                                totalStr.toLongOrNull()?.let { totalBytes = it }
                            }
                        }

                        var chunkRead = 0L
                        conn.inputStream.use { input ->
                            while (true) {
                                checkCancelled()
                                val n = input.read(buffer)
                                if (n == -1) break
                                fos.write(buffer, 0, n)
                                downloaded += n
                                chunkRead += n
                                lastEmitMs = maybeEmitProgress(downloaded, totalBytes, lastEmitMs)
                            }
                        }

                        if (chunkRead == 0L || (totalBytes > 0L && downloaded >= totalBytes)) {
                            break
                        }
                    } else if (code == HttpURLConnection.HTTP_OK) {
                        if (downloaded > 0L) {
                            throw IllegalStateException("El servidor devolvió HTTP 200 en medio de una descarga por rangos.")
                        }
                        val len = conn.contentLengthLong
                        if (len > 0L) totalBytes = len

                        conn.inputStream.use { input ->
                            while (true) {
                                checkCancelled()
                                val n = input.read(buffer)
                                if (n == -1) break
                                fos.write(buffer, 0, n)
                                downloaded += n
                                lastEmitMs = maybeEmitProgress(downloaded, totalBytes, lastEmitMs)
                            }
                        }
                        break
                    } else if (code == 416 && downloaded > 0L) {
                        break
                    } else {
                        val host = runCatching { URL(streamUrl).host }.getOrDefault("desconocido")
                        throw IllegalStateException("HTTP $code descargando audio desde$host")
                    }
                } finally {
                    conn.disconnect()
                }
            }

            fos.flush()
            emitProgress(downloaded, if (totalBytes > 0L) totalBytes else downloaded)
            return downloaded
        } catch (e: Exception) {
            runCatching { fos.close() }
            if (partFile.exists()) partFile.delete()
            throw e
        } finally {
            runCatching { fos.close() }
        }
    }

    private fun maybeEmitProgress(received: Long, total: Long, lastEmitMs: Long): Long {
        val now = System.currentTimeMillis()
        if (now - lastEmitMs >= 150L || (total > 0L && received >= total)) {
            emitProgress(received, total)
            return now
        }
        return lastEmitMs
    }

    private fun emitProgress(received: Long, total: Long) {
        mainHandler.post {
            channel.invokeMethod(
                "onProgress",
                mapOf("received" to received, "total" to total),
            )
        }
    }

    private fun emitLog(message: String) {
        mainHandler.post {
            channel.invokeMethod("onLog", mapOf("message" to message))
        }
    }

    private fun checkCancelled() {
        if (cancelled.get() || Thread.currentThread().isInterrupted) {
            throw IllegalStateException("CANCELLED")
        }
    }

    private class SimpleDownloader : Downloader() {
        @Suppress("DEPRECATION")
        override fun execute(request: Request): Response {
            val url = request.url()
            val conn = (URL(url).openConnection() as HttpURLConnection).apply {
                requestMethod = request.httpMethod()
                connectTimeout = 15_000
                readTimeout = 30_000
                instanceFollowRedirects = true
            }

            try {
                var hasUserAgent = false
                for ((key, values) in request.headers()) {
                    if (key.equals("User-Agent", ignoreCase = true)) {
                        hasUserAgent = true
                    }
                    for (value in values) {
                        conn.addRequestProperty(key, value)
                    }
                }
                if (!hasUserAgent) {
                    conn.setRequestProperty("User-Agent", DEFAULT_USER_AGENT)
                }

                val bodyBytes = request.dataToSend()
                if (bodyBytes != null && bodyBytes.isNotEmpty()) {
                    conn.doOutput = true
                    conn.setFixedLengthStreamingMode(bodyBytes.size)
                    conn.outputStream.use { out ->
                        out.write(bodyBytes)
                        out.flush()
                    }
                }

                val code = conn.responseCode
                val message = conn.responseMessage ?: ""
                val latestUrl = conn.url.toString()

                if (code == 429) {
                    throw ReCaptchaException("reCaptcha Challenge requested", latestUrl)
                }

                val rawStream: InputStream? = if (code in 200..399) {
                    conn.inputStream
                } else {
                    conn.errorStream
                }
                val responseBody = rawStream?.use { stream ->
                    val decoded = if (conn.contentEncoding.equals("gzip", ignoreCase = true)) {
                        GZIPInputStream(stream)
                    } else {
                        stream
                    }
                    decoded.bufferedReader(Charsets.UTF_8).use { it.readText() }
                }

                val cleanHeaders = mutableMapOf<String, List<String>>()
                for ((key, value) in conn.headerFields) {
                    if (key != null && value != null) {
                        cleanHeaders[key] = value
                    }
                }

                return Response(code, message, cleanHeaders, responseBody, latestUrl)
            } finally {
                conn.disconnect()
            }
        }
    }

    companion object {
        private val initLock = Any()
        private var initialized = false
        private const val DEFAULT_USER_AGENT =
            "Mozilla/5.0 (Windows NT 10.0; rv:128.0) Gecko/20100101 Firefox/128.0"
    }
}
