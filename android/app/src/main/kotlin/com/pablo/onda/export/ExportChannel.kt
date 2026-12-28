package com.pablo.onda.export

import android.app.Activity
import android.content.ContentResolver
import android.content.ContentUris
import android.content.ContentValues
import android.content.Intent
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.BufferedInputStream
import java.io.BufferedOutputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.security.MessageDigest
import java.util.Locale
import java.util.concurrent.Executors
import java.util.zip.Deflater
import java.util.zip.ZipEntry
import java.util.zip.ZipInputStream
import java.util.zip.ZipOutputStream

class ExportChannel(
    private val activity: Activity,
) : MethodChannel.MethodCallHandler {

    private val mainHandler = Handler(Looper.getMainLooper())
    private val executor = Executors.newSingleThreadExecutor()

    private var pendingSafResult: MethodChannel.Result? = null
    private var pendingRequestCode: Int? = null
    private var pendingJsonContent: String? = null
    private var pendingZipManifestJson: String? = null
    private var pendingZipFiles: List<*>? = null
    private var pendingLibraryDir: String? = null
    private var pendingCoversDir: String? = null
    private var tempCounter = 0

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "exportTracks" -> {
                val rawTracks = call.argument<List<*>>("tracks")
                if (rawTracks == null) {
                    result.error("INVALID_ARGS", "Falta la lista de pistas.", null)
                    return
                }
                executor.execute {
                    val summary = exportTracksToPublicMusic(rawTracks)
                    mainHandler.post { result.success(summary) }
                }
            }

            "importAudioFiles" -> {
                val libraryDir = call.argument<String>("libraryDir")?.trim().orEmpty()
                if (libraryDir.isBlank()) {
                    result.error("INVALID_ARGS", "Falta el directorio de destino.", null)
                    return
                }
                if (pendingSafResult != null) {
                    result.error("BUSY", "Ya hay un selector de archivos abierto.", null)
                    return
                }
                val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "*/*"
                    putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                    putExtra(
                        Intent.EXTRA_MIME_TYPES,
                        arrayOf(
                            "audio/*",
                            "video/webm",
                            "application/ogg",
                            "application/octet-stream",
                        ),
                    )
                }
                launchSaf(result, REQ_IMPORT_AUDIO_FILES, intent, libraryDir = libraryDir)
            }

            "importAudioFolder" -> {
                val libraryDir = call.argument<String>("libraryDir")?.trim().orEmpty()
                if (libraryDir.isBlank()) {
                    result.error("INVALID_ARGS", "Falta el directorio de destino.", null)
                    return
                }
                if (pendingSafResult != null) {
                    result.error("BUSY", "Ya hay un selector de archivos abierto.", null)
                    return
                }
                val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
                launchSaf(result, REQ_IMPORT_AUDIO_FOLDER, intent, libraryDir = libraryDir)
            }

            "saveBackupJson" -> {
                val content = call.argument<String>("content")
                val fileName = call.argument<String>("fileName")?.trim().orEmpty()
                    .ifBlank { "onda_backup.json" }
                if (content == null) {
                    result.error("INVALID_ARGS", "Falta el contenido del backup.", null)
                    return
                }
                if (pendingSafResult != null) {
                    result.error("BUSY", "Ya hay un selector de archivos abierto.", null)
                    return
                }
                val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "application/json"
                    putExtra(Intent.EXTRA_TITLE, fileName)
                }
                launchSaf(result, REQ_SAVE_BACKUP, intent, jsonContent = content)
            }

            "pickBackupJson" -> {
                if (pendingSafResult != null) {
                    result.error("BUSY", "Ya hay un selector de archivos abierto.", null)
                    return
                }
                val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "*/*"
                    putExtra(
                        Intent.EXTRA_MIME_TYPES,
                        arrayOf("application/json", "text/plain", "application/octet-stream"),
                    )
                }
                launchSaf(result, REQ_PICK_BACKUP, intent)
            }

            "createFullBackupZip" -> {
                val manifestJson = call.argument<String>("manifestJson")
                val rawFiles = call.argument<List<*>>("files")
                val fileName = call.argument<String>("fileName")?.trim().orEmpty()
                    .ifBlank { "onda_copia_completa.zip" }
                if (manifestJson == null || rawFiles == null) {
                    result.error("INVALID_ARGS", "Faltan datos para crear la copia completa.", null)
                    return
                }
                if (pendingSafResult != null) {
                    result.error("BUSY", "Ya hay un selector de archivos abierto.", null)
                    return
                }
                val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "application/zip"
                    putExtra(Intent.EXTRA_TITLE, fileName)
                }
                launchSaf(
                    result,
                    REQ_CREATE_FULL_ZIP,
                    intent,
                    zipManifest = manifestJson,
                    zipFiles = rawFiles,
                )
            }

            "restoreFullBackupZip" -> {
                val libraryDir = call.argument<String>("libraryDir")?.trim().orEmpty()
                val coversDir = call.argument<String>("coversDir")?.trim().orEmpty()
                if (libraryDir.isBlank() || coversDir.isBlank()) {
                    result.error("INVALID_ARGS", "Faltan directorios de destino.", null)
                    return
                }
                if (pendingSafResult != null) {
                    result.error("BUSY", "Ya hay un selector de archivos abierto.", null)
                    return
                }
                val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "*/*"
                    putExtra(
                        Intent.EXTRA_MIME_TYPES,
                        arrayOf("application/zip", "application/x-zip-compressed", "application/octet-stream"),
                    )
                }
                launchSaf(
                    result,
                    REQ_RESTORE_FULL_ZIP,
                    intent,
                    libraryDir = libraryDir,
                    coversDir = coversDir,
                )
            }

            else -> result.notImplemented()
        }
    }

    private fun launchSaf(
        result: MethodChannel.Result,
        requestCode: Int,
        intent: Intent,
        jsonContent: String? = null,
        zipManifest: String? = null,
        zipFiles: List<*>? = null,
        libraryDir: String? = null,
        coversDir: String? = null,
    ) {
        pendingSafResult = result
        pendingRequestCode = requestCode
        pendingJsonContent = jsonContent
        pendingZipManifestJson = zipManifest
        pendingZipFiles = zipFiles
        pendingLibraryDir = libraryDir
        pendingCoversDir = coversDir
        try {
            @Suppress("DEPRECATION")
            activity.startActivityForResult(intent, requestCode)
        } catch (e: Exception) {
            clearPending()
            result.error("SAF_LAUNCH_ERROR", e.message ?: "No se pudo abrir el selector.", null)
        }
    }

    fun handleActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        val currentReq = pendingRequestCode ?: return false
        if (requestCode != currentReq) return false

        val callback = pendingSafResult
        val jsonContent = pendingJsonContent
        val zipManifestJson = pendingZipManifestJson
        val zipFiles = pendingZipFiles
        val libraryDir = pendingLibraryDir
        val coversDir = pendingCoversDir
        clearPending()

        if (callback == null) return true

        if (resultCode != Activity.RESULT_OK || data == null) {
            respondCancelled(callback, requestCode)
            return true
        }

        when (requestCode) {
            REQ_IMPORT_AUDIO_FILES -> {
                val uris = ArrayList<Uri>()
                val clip = data.clipData
                if (clip != null && clip.itemCount > 0) {
                    for (i in 0 until clip.itemCount) {
                        val itemUri = clip.getItemAt(i)?.uri
                        if (itemUri != null) {
                            uris.add(itemUri)
                        }
                    }
                } else {
                    val single = data.data
                    if (single != null) {
                        uris.add(single)
                    }
                }
                if (uris.isEmpty()) {
                    callback.success(mapOf("cancelled" to true))
                    return true
                }
                val libPath = libraryDir.orEmpty()
                executor.execute {
                    try {
                        val summary = importAudioUris(uris, libPath)
                        mainHandler.post { callback.success(summary) }
                    } catch (e: Exception) {
                        mainHandler.post {
                            callback.error("IMPORT_AUDIO_ERROR", e.message ?: e.javaClass.simpleName, null)
                        }
                    }
                }
            }

            REQ_IMPORT_AUDIO_FOLDER -> {
                val treeUri = data.data
                if (treeUri == null) {
                    callback.success(mapOf("cancelled" to true))
                    return true
                }
                val libPath = libraryDir.orEmpty()
                executor.execute {
                    try {
                        val summary = importAudioFromTree(treeUri, libPath)
                        mainHandler.post { callback.success(summary) }
                    } catch (e: Exception) {
                        mainHandler.post {
                            callback.error("IMPORT_FOLDER_ERROR", e.message ?: e.javaClass.simpleName, null)
                        }
                    }
                }
            }

            REQ_SAVE_BACKUP -> {
                val uri = data.data
                if (uri == null) {
                    callback.success(false)
                    return true
                }
                val payload = jsonContent.orEmpty()
                executor.execute {
                    try {
                        activity.contentResolver.openOutputStream(uri, "wt")?.use { out ->
                            out.write(payload.toByteArray(Charsets.UTF_8))
                            out.flush()
                        } ?: throw IllegalStateException("No se pudo abrir el destino para escribir.")
                        mainHandler.post { callback.success(true) }
                    } catch (e: Exception) {
                        mainHandler.post {
                            callback.error("BACKUP_WRITE_ERROR", e.message ?: "Error guardando JSON.", null)
                        }
                    }
                }
            }

            REQ_PICK_BACKUP -> {
                val uri = data.data
                if (uri == null) {
                    callback.success(null)
                    return true
                }
                executor.execute {
                    try {
                        val text = activity.contentResolver.openInputStream(uri)?.use { input ->
                            input.bufferedReader(Charsets.UTF_8).readText()
                        } ?: throw IllegalStateException("No se pudo leer el archivo seleccionado.")
                        mainHandler.post { callback.success(text) }
                    } catch (e: Exception) {
                        mainHandler.post {
                            callback.error("BACKUP_READ_ERROR", e.message ?: "Error leyendo JSON.", null)
                        }
                    }
                }
            }

            REQ_CREATE_FULL_ZIP -> {
                val uri = data.data
                if (uri == null) {
                    callback.success(mapOf("saved" to false))
                    return true
                }
                val manifest = zipManifestJson.orEmpty()
                val files = zipFiles.orEmpty()
                executor.execute {
                    try {
                        val summary = writeFullBackupZip(uri, manifest, files)
                        mainHandler.post { callback.success(summary) }
                    } catch (e: Exception) {
                        mainHandler.post {
                            callback.error("ZIP_WRITE_ERROR", e.message ?: e.javaClass.simpleName, null)
                        }
                    }
                }
            }

            REQ_RESTORE_FULL_ZIP -> {
                val uri = data.data
                if (uri == null) {
                    callback.success(mapOf("cancelled" to true))
                    return true
                }
                val libPath = libraryDir.orEmpty()
                val covPath = coversDir.orEmpty()
                executor.execute {
                    try {
                        val summary = extractFullBackupZip(uri, libPath, covPath)
                        mainHandler.post { callback.success(summary) }
                    } catch (e: Exception) {
                        mainHandler.post {
                            callback.error("ZIP_READ_ERROR", e.message ?: e.javaClass.simpleName, null)
                        }
                    }
                }
            }
        }
        return true
    }

    private fun respondCancelled(callback: MethodChannel.Result, requestCode: Int) {
        when (requestCode) {
            REQ_SAVE_BACKUP -> callback.success(false)
            REQ_PICK_BACKUP -> callback.success(null)
            REQ_CREATE_FULL_ZIP -> callback.success(mapOf("saved" to false))
            REQ_RESTORE_FULL_ZIP,
            REQ_IMPORT_AUDIO_FILES,
            REQ_IMPORT_AUDIO_FOLDER,
            -> callback.success(mapOf("cancelled" to true))
        }
    }

    fun dispose() {
        clearPending()
        executor.shutdownNow()
    }

    private fun clearPending() {
        pendingSafResult = null
        pendingRequestCode = null
        pendingJsonContent = null
        pendingZipManifestJson = null
        pendingZipFiles = null
        pendingLibraryDir = null
        pendingCoversDir = null
    }

    private fun importAudioUris(uris: List<Uri>, libraryDirPath: String): Map<String, Any?> {
        val libraryDir = File(libraryDirPath).apply { if (!exists()) mkdirs() }
        val libraryPrefix = libraryDir.canonicalPath + File.separator
        val importedItems = ArrayList<Any>()
        var skipped = 0
        var failed = 0
        var lastError: String? = null

        for (uri in uris) {
            val name = queryDisplayName(uri)
            try {
                val probed = copyAndProbeAudio(uri, name, libraryDir, libraryPrefix)
                if (probed == null) {
                    skipped++
                } else {
                    importedItems.add(probed)
                }
            } catch (e: Exception) {
                failed++
                lastError = e.message ?: e.javaClass.simpleName
            }
        }

        return mapOf(
            "cancelled" to false,
            "items" to importedItems,
            "skipped" to skipped,
            "failed" to failed,
            "lastError" to lastError,
        )
    }

    private fun importAudioFromTree(treeUri: Uri, libraryDirPath: String): Map<String, Any?> {
        val libraryDir = File(libraryDirPath).apply { if (!exists()) mkdirs() }
        val libraryPrefix = libraryDir.canonicalPath + File.separator
        val resolver = activity.contentResolver
        val treeDocId = DocumentsContract.getTreeDocumentId(treeUri)
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, treeDocId)
        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
        )

        val candidateUris = ArrayList<Uri>()
        val candidateNames = ArrayList<String>()
        resolver.query(childrenUri, projection, null, null, null)?.use { cursor ->
            val idIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
            val nameIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
            val mimeIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_MIME_TYPE)
            while (cursor.moveToNext()) {
                val docId = if (idIdx >= 0) cursor.getString(idIdx).orEmpty() else ""
                val name = if (nameIdx >= 0) cursor.getString(nameIdx).orEmpty() else ""
                val mime = if (mimeIdx >= 0) cursor.getString(mimeIdx).orEmpty() else ""
                if (docId.isBlank()) continue
                if (mime == DocumentsContract.Document.MIME_TYPE_DIR) continue
                val childUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, docId)
                candidateUris.add(childUri)
                candidateNames.add(name)
            }
        }

        val importedItems = ArrayList<Any>()
        var skipped = 0
        var failed = 0
        var lastError: String? = null

        for (i in candidateUris.indices) {
            try {
                val probed = copyAndProbeAudio(candidateUris[i], candidateNames[i], libraryDir, libraryPrefix)
                if (probed == null) {
                    skipped++
                } else {
                    importedItems.add(probed)
                }
            } catch (e: Exception) {
                failed++
                lastError = e.message ?: e.javaClass.simpleName
            }
        }

        return mapOf(
            "cancelled" to false,
            "items" to importedItems,
            "skipped" to skipped,
            "failed" to failed,
            "lastError" to lastError,
        )
    }

    private fun copyAndProbeAudio(
        uri: Uri,
        rawDisplayName: String,
        libraryDir: File,
        libraryPrefix: String,
    ): Map<String, Any?>? {
        val resolver = activity.contentResolver
        val displayName = rawDisplayName.trim()
        val extFromName = displayName.substringAfterLast('.', "").lowercase(Locale.US)
        val mimeType = resolver.getType(uri).orEmpty().lowercase(Locale.US)
        val extFromMime = if (mimeType.isNotBlank()) {
            MimeTypeMap.getSingleton().getExtensionFromMimeType(mimeType).orEmpty().lowercase(Locale.US)
        } else {
            ""
        }

        val ext = when {
            extFromName in ALLOWED_AUDIO_EXTS -> extFromName
            extFromMime in ALLOWED_AUDIO_EXTS -> extFromMime
            else -> return null
        }

        tempCounter++
        val tmpFile = File(libraryDir, "import_${System.currentTimeMillis()}_$tempCounter.tmp")
        var writtenBytes = 0L
        val sha = MessageDigest.getInstance("SHA-256")
        val buffer = ByteArray(64 * 1024)

        try {
            resolver.openInputStream(uri)?.use { input ->
                FileOutputStream(tmpFile).use { out ->
                    var read = input.read(buffer)
                    while (read >= 0) {
                        if (read > 0) {
                            sha.update(buffer, 0, read)
                            out.write(buffer, 0, read)
                            writtenBytes += read
                        }
                        read = input.read(buffer)
                    }
                    out.flush()
                }
            } ?: throw IllegalStateException("No se pudo abrir $displayName.")

            if (writtenBytes <= 0L) {
                throw IllegalStateException("El archivo $displayName está vacío.")
            }

            var durationMs = 0L
            var embeddedTitle = ""
            var embeddedArtist = ""
            var bitrateKbps = 0

            val retriever = MediaMetadataRetriever()
            try {
                retriever.setDataSource(tmpFile.absolutePath)
                durationMs = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
                    ?.toLongOrNull() ?: 0L
                embeddedTitle = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_TITLE)
                    .orEmpty().trim()
                embeddedArtist = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_ARTIST)
                    .orEmpty().trim()
                val bps = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_BITRATE)
                    ?.toLongOrNull() ?: 0L
                if (bps > 0L) {
                    bitrateKbps = (bps / 1000L).toInt()
                }
            } catch (_: Exception) {
                // Si el contenedor no expone metadatos, usamos los datos del nombre de archivo.
            } finally {
                runCatching { retriever.release() }
            }

            val digest = sha.digest()
            val hex = StringBuilder(16)
            for (i in 0 until minOf(8, digest.size)) {
                hex.append(String.format(Locale.US, "%02x", digest[i]))
            }
            val trackId = "imp_$hex"
            val dest = File(libraryDir, "$trackId.$ext")
            if (!dest.canonicalPath.startsWith(libraryPrefix)) {
                throw IllegalStateException("Ruta de destino no válida para $displayName.")
            }

            val alreadyOnDisk = dest.exists() && dest.length() == writtenBytes
            if (alreadyOnDisk) {
                runCatching { tmpFile.delete() }
            } else {
                if (dest.exists()) {
                    dest.delete()
                }
                if (!tmpFile.renameTo(dest)) {
                    tmpFile.copyTo(dest, overwrite = true)
                    tmpFile.delete()
                }
            }

            val baseName = if (displayName.contains('.')) {
                displayName.substringBeforeLast('.')
            } else {
                displayName
            }
            val parsed = parseArtistAndTitle(baseName)
            val finalTitle = embeddedTitle.ifBlank { parsed.second }.ifBlank { "Sin título" }
            val finalArtist = embeddedArtist.ifBlank { parsed.first }.ifBlank { "Desconocido" }

            return mapOf(
                "id" to trackId,
                "localPath" to dest.absolutePath,
                "title" to finalTitle,
                "artist" to finalArtist,
                "durationMs" to durationMs,
                "codec" to codecForExt(ext),
                "bitrateKbps" to bitrateKbps,
                "fileSizeBytes" to writtenBytes,
                "alreadyOnDisk" to alreadyOnDisk,
            )
        } catch (e: Exception) {
            runCatching { if (tmpFile.exists()) tmpFile.delete() }
            throw e
        }
    }

    private fun parseArtistAndTitle(rawBaseName: String): Pair<String, String> {
        val cleaned = rawBaseName.trim()
        val sepIndex = cleaned.indexOf(" - ")
        if (sepIndex > 0 && sepIndex + 3 < cleaned.length) {
            val artist = cleaned.substring(0, sepIndex).trim().ifBlank { "Desconocido" }
            val title = cleaned.substring(sepIndex + 3).trim().ifBlank { cleaned }
            return Pair(artist, title)
        }
        return Pair("Desconocido", cleaned.ifBlank { "Sin título" })
    }

    private fun queryDisplayName(uri: Uri): String {
        return runCatching {
            activity.contentResolver.query(
                uri,
                arrayOf(OpenableColumns.DISPLAY_NAME),
                null,
                null,
                null,
            )?.use { cursor ->
                if (cursor.moveToFirst()) cursor.getString(0).orEmpty() else ""
            }
        }.getOrNull().orEmpty()
    }

    private fun codecForExt(ext: String): String = when (ext) {
        "webm", "opus", "ogg" -> "opus"
        "m4a", "mp4", "aac" -> "m4a"
        else -> ext
    }

    private fun writeFullBackupZip(
        uri: Uri,
        manifestJson: String,
        files: List<*>,
    ): Map<String, Any?> {
        var filesAdded = 0
        var missingFiles = 0
        var bytesCopied = 0L
        val seenPaths = HashSet<String>()

        activity.contentResolver.openOutputStream(uri, "wt")?.use { out ->
            ZipOutputStream(BufferedOutputStream(out)).use { zos ->
                zos.setLevel(Deflater.DEFAULT_COMPRESSION)
                val manifestBytes = manifestJson.toByteArray(Charsets.UTF_8)
                zos.putNextEntry(ZipEntry("manifest.json"))
                zos.write(manifestBytes)
                zos.closeEntry()
                bytesCopied += manifestBytes.size

                zos.setLevel(Deflater.NO_COMPRESSION)
                val buffer = ByteArray(64 * 1024)
                for (rawItem in files) {
                    val item = rawItem as? Map<*, *> ?: continue
                    val zipPath = (item["zipPath"] as? String)?.trim().orEmpty()
                    val localPath = (item["localPath"] as? String)?.trim().orEmpty()
                    if (!isSafeZipPath(zipPath) || localPath.isBlank()) {
                        missingFiles++
                        continue
                    }
                    val src = File(localPath)
                    if (!src.exists() || !src.isFile) {
                        missingFiles++
                        continue
                    }
                    if (!seenPaths.add(zipPath)) continue

                    zos.putNextEntry(ZipEntry(zipPath))
                    FileInputStream(src).use { input ->
                        var read = input.read(buffer)
                        while (read >= 0) {
                            if (read > 0) {
                                zos.write(buffer, 0, read)
                                bytesCopied += read
                            }
                            read = input.read(buffer)
                        }
                    }
                    zos.closeEntry()
                    filesAdded++
                }
                zos.flush()
            }
        } ?: throw IllegalStateException("No se pudo abrir el archivo ZIP para escribir.")

        return mapOf(
            "saved" to true,
            "filesAdded" to filesAdded,
            "missingFiles" to missingFiles,
            "bytesWritten" to bytesCopied,
        )
    }

    private fun extractFullBackupZip(
        uri: Uri,
        libraryDirPath: String,
        coversDirPath: String,
    ): Map<String, Any?> {
        val libraryDir = File(libraryDirPath).apply { if (!exists()) mkdirs() }
        val coversDir = File(coversDirPath).apply { if (!exists()) mkdirs() }
        val libraryPrefix = libraryDir.canonicalPath + File.separator
        val coversPrefix = coversDir.canonicalPath + File.separator

        var manifestJson: String? = null
        val extractedAudio = HashMap<String, String>()
        val extractedCovers = HashMap<String, String>()
        var skippedEntries = 0
        val buffer = ByteArray(64 * 1024)

        activity.contentResolver.openInputStream(uri)?.use { input ->
            ZipInputStream(BufferedInputStream(input)).use { zis ->
                var entry = zis.nextEntry
                while (entry != null) {
                    val name = entry.name.replace('\\', '/').trim()
                    if (!entry.isDirectory) {
                        when {
                            name == "manifest.json" -> {
                                manifestJson = readLimitedUtf8(zis, MAX_MANIFEST_BYTES)
                            }
                            name.startsWith("audio/") -> {
                                val fileName = name.removePrefix("audio/")
                                if (isSafeSingleFileName(fileName)) {
                                    val dest = File(libraryDir, fileName)
                                    if (dest.canonicalPath.startsWith(libraryPrefix)) {
                                        extractEntryAtomic(zis, dest, buffer)
                                        extractedAudio[name] = dest.absolutePath
                                    } else {
                                        skippedEntries++
                                    }
                                } else {
                                    skippedEntries++
                                }
                            }
                            name.startsWith("covers/") -> {
                                val fileName = name.removePrefix("covers/")
                                if (isSafeSingleFileName(fileName)) {
                                    val dest = File(coversDir, fileName)
                                    if (dest.canonicalPath.startsWith(coversPrefix)) {
                                        extractEntryAtomic(zis, dest, buffer)
                                        extractedCovers[name] = dest.absolutePath
                                    } else {
                                        skippedEntries++
                                    }
                                } else {
                                    skippedEntries++
                                }
                            }
                            else -> skippedEntries++
                        }
                    }
                    zis.closeEntry()
                    entry = zis.nextEntry
                }
            }
        } ?: throw IllegalStateException("No se pudo abrir el archivo ZIP seleccionado.")

        if (manifestJson.isNullOrBlank()) {
            throw IllegalStateException("El archivo ZIP no contiene manifest.json de Onda.")
        }

        return mapOf(
            "cancelled" to false,
            "manifestJson" to manifestJson,
            "extractedAudio" to extractedAudio,
            "extractedCovers" to extractedCovers,
            "skippedEntries" to skippedEntries,
        )
    }

    private fun extractEntryAtomic(
        zis: ZipInputStream,
        dest: File,
        buffer: ByteArray,
    ) {
        val parent = dest.parentFile ?: throw IllegalStateException("Destino inválido.")
        val tmp = File(parent, "${dest.name}.restore.tmp")
        try {
            FileOutputStream(tmp).use { out ->
                var read = zis.read(buffer)
                while (read >= 0) {
                    if (read > 0) {
                        out.write(buffer, 0, read)
                    }
                    read = zis.read(buffer)
                }
                out.flush()
            }
            if (dest.exists()) {
                dest.delete()
            }
            if (!tmp.renameTo(dest)) {
                tmp.copyTo(dest, overwrite = true)
                tmp.delete()
            }
        } catch (e: Exception) {
            runCatching { if (tmp.exists()) tmp.delete() }
            throw e
        }
    }

    private fun readLimitedUtf8(zis: ZipInputStream, maxBytes: Int): String {
        val baos = ByteArrayOutputStream()
        val buf = ByteArray(8 * 1024)
        var total = 0
        var read = zis.read(buf)
        while (read >= 0) {
            if (read > 0) {
                total += read
                if (total > maxBytes) {
                    throw IllegalStateException("manifest.json excede el tamaño permitido.")
                }
                baos.write(buf, 0, read)
            }
            read = zis.read(buf)
        }
        return String(baos.toByteArray(), Charsets.UTF_8)
    }

    private fun isSafeSingleFileName(name: String): Boolean {
        return name.isNotBlank() &&
            !name.contains('/') &&
            !name.contains('\\') &&
            !name.contains('\u0000') &&
            name != "." &&
            name != ".."
    }

    private fun isSafeZipPath(path: String): Boolean {
        if (path.startsWith("audio/")) {
            return isSafeSingleFileName(path.removePrefix("audio/"))
        }
        if (path.startsWith("covers/")) {
            return isSafeSingleFileName(path.removePrefix("covers/"))
        }
        return false
    }

    private fun exportTracksToPublicMusic(entries: List<*>): Map<String, Any?> {
        var exported = 0
        var skipped = 0
        var failed = 0
        var lastError: String? = null
        val usedDirectories = LinkedHashSet<String>()

        val resolver = activity.contentResolver
        val musicRelPath = "${Environment.DIRECTORY_MUSIC}/Onda/"
        val downloadsRelPath = "${Environment.DIRECTORY_DOWNLOADS}/Onda/"

        for (rawEntry in entries) {
            val entry = rawEntry as? Map<*, *> ?: continue
            val localPath = (entry["localPath"] as? String).orEmpty()
            val title = (entry["title"] as? String).orEmpty().ifBlank { "audio" }
            val artist = (entry["artist"] as? String).orEmpty()
            val src = File(localPath)

            if (localPath.isBlank() || !src.exists() || !src.isFile) {
                failed++
                lastError = "Archivo local no encontrado: ${src.name.ifBlank { localPath }}"
                continue
            }

            val ext = (entry["ext"] as? String).orEmpty()
                .lowercase(Locale.US)
                .replace(Regex("[^a-z0-9]"), "")
                .ifBlank { src.extension.lowercase(Locale.US).ifBlank { "webm" } }

            val baseLabel = if (artist.isNotBlank() && artist != "Desconocido") {
                "$artist - $title"
            } else {
                title
            }
            val displayName = "${sanitizeFileName(baseLabel, src.nameWithoutExtension)}.$ext"
            val mimeType = mimeTypeForExt(ext)

            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    val audioCollection =
                        MediaStore.Audio.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
                    val downloadsCollection =
                        MediaStore.Downloads.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)

                    if (findExistingUri(resolver, audioCollection, displayName, musicRelPath) != null) {
                        usedDirectories.add("Music/Onda")
                        skipped++
                        continue
                    }
                    if (findExistingUri(resolver, downloadsCollection, displayName, downloadsRelPath) != null) {
                        usedDirectories.add("Download/Onda")
                        skipped++
                        continue
                    }

                    var audioErr: Exception? = null
                    val savedInMusic = try {
                        insertMediaStoreFile(
                            resolver = resolver,
                            collection = audioCollection,
                            relativePath = musicRelPath,
                            displayName = displayName,
                            mimeType = mimeType,
                            title = title,
                            artist = artist,
                            isAudioCollection = true,
                            src = src,
                        )
                        true
                    } catch (e: Exception) {
                        audioErr = e
                        false
                    }

                    if (savedInMusic) {
                        usedDirectories.add("Music/Onda")
                        exported++
                    } else {
                        try {
                            insertMediaStoreFile(
                                resolver = resolver,
                                collection = downloadsCollection,
                                relativePath = downloadsRelPath,
                                displayName = displayName,
                                mimeType = mimeType,
                                title = title,
                                artist = artist,
                                isAudioCollection = false,
                                src = src,
                            )
                            usedDirectories.add("Download/Onda")
                            exported++
                        } catch (_: Exception) {
                            try {
                                insertMediaStoreFile(
                                    resolver = resolver,
                                    collection = downloadsCollection,
                                    relativePath = downloadsRelPath,
                                    displayName = displayName,
                                    mimeType = "application/octet-stream",
                                    title = title,
                                    artist = artist,
                                    isAudioCollection = false,
                                    src = src,
                                )
                                usedDirectories.add("Download/Onda")
                                exported++
                            } catch (dlErr: Exception) {
                                val firstMsg = audioErr?.message ?: audioErr?.javaClass?.simpleName ?: ""
                                val secondMsg = dlErr.message ?: dlErr.javaClass.simpleName
                                throw IllegalStateException(
                                    "Music ($ext): $firstMsg | Download: $secondMsg",
                                )
                            }
                        }
                    }
                } else {
                    @Suppress("DEPRECATION")
                    val targetDir = File(
                        Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_MUSIC),
                        "Onda",
                    )
                    if (!targetDir.exists() && !targetDir.mkdirs()) {
                        throw IllegalStateException("No se pudo crear ${targetDir.absolutePath}.")
                    }
                    val dst = File(targetDir, displayName)
                    if (dst.exists()) {
                        usedDirectories.add("Music/Onda")
                        skipped++
                        continue
                    }
                    FileInputStream(src).use { input ->
                        FileOutputStream(dst).use { out ->
                            input.copyTo(out)
                            out.flush()
                        }
                    }
                    usedDirectories.add("Music/Onda")
                    exported++
                }
            } catch (e: Exception) {
                failed++
                lastError = e.message ?: e.javaClass.simpleName
            }
        }

        val directoryLabel = if (usedDirectories.isEmpty()) {
            "Music/Onda"
        } else {
            usedDirectories.joinToString(" y ")
        }

        return mapOf(
            "exported" to exported,
            "skipped" to skipped,
            "failed" to failed,
            "directory" to directoryLabel,
            "lastError" to lastError,
        )
    }

    private fun insertMediaStoreFile(
        resolver: ContentResolver,
        collection: Uri,
        relativePath: String,
        displayName: String,
        mimeType: String,
        title: String,
        artist: String,
        isAudioCollection: Boolean,
        src: File,
    ) {
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, displayName)
            put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
            put(MediaStore.MediaColumns.RELATIVE_PATH, relativePath)
            put(MediaStore.MediaColumns.IS_PENDING, 1)
            if (isAudioCollection) {
                put(MediaStore.Audio.Media.TITLE, title)
                if (artist.isNotBlank() && artist != "Desconocido") {
                    put(MediaStore.Audio.Media.ARTIST, artist)
                }
                put(MediaStore.Audio.Media.IS_MUSIC, 1)
            }
        }

        val insertedUri = resolver.insert(collection, values)
            ?: throw IllegalStateException("MediaStore devolvió null para $displayName ($mimeType).")

        try {
            resolver.openOutputStream(insertedUri)?.use { out ->
                FileInputStream(src).use { input ->
                    input.copyTo(out, bufferSize = 64 * 1024)
                }
                out.flush()
            } ?: throw IllegalStateException("No se pudo abrir salida en MediaStore.")

            val done = ContentValues().apply {
                put(MediaStore.MediaColumns.IS_PENDING, 0)
            }
            resolver.update(insertedUri, done, null, null)
        } catch (copyErr: Exception) {
            runCatching { resolver.delete(insertedUri, null, null) }
            throw copyErr
        }
    }

    private fun findExistingUri(
        resolver: ContentResolver,
        collection: Uri,
        displayName: String,
        relativePath: String,
    ): Uri? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return null
        val projection = arrayOf(MediaStore.MediaColumns._ID)
        val selection =
            "${MediaStore.MediaColumns.DISPLAY_NAME} = ? AND ${MediaStore.MediaColumns.RELATIVE_PATH} = ? AND ${MediaStore.MediaColumns.IS_PENDING} = 0"
        val selectionArgs = arrayOf(displayName, relativePath)
        return resolver.query(
            collection,
            projection,
            selection,
            selectionArgs,
            null,
        )?.use { cursor ->
            if (cursor.moveToFirst()) {
                ContentUris.withAppendedId(collection, cursor.getLong(0))
            } else {
                null
            }
        }
    }

    private fun sanitizeFileName(raw: String, fallback: String): String {
        val cleaned = raw
            .replace(Regex("[\\\\/:*?\"<>|\\u0000-\\u001F]+"), "_")
            .replace(Regex("\\s+"), " ")
            .trim()
            .trim('.')
        val safe = if (cleaned.isEmpty()) fallback else cleaned
        return if (safe.length > 120) safe.substring(0, 120).trim() else safe
    }

    private fun mimeTypeForExt(ext: String): String = when (ext) {
        "webm" -> "audio/webm"
        "opus", "ogg" -> "audio/ogg"
        "m4a", "mp4" -> "audio/mp4"
        "mp3" -> "audio/mpeg"
        "flac" -> "audio/flac"
        "wav" -> "audio/wav"
        else -> "application/octet-stream"
    }

    companion object {
        private const val REQ_SAVE_BACKUP = 4101
        private const val REQ_PICK_BACKUP = 4102
        private const val REQ_CREATE_FULL_ZIP = 4103
        private const val REQ_RESTORE_FULL_ZIP = 4104
        private const val REQ_IMPORT_AUDIO_FILES = 4105
        private const val REQ_IMPORT_AUDIO_FOLDER = 4106
        private const val MAX_MANIFEST_BYTES = 20 * 1024 * 1024
        private val ALLOWED_AUDIO_EXTS = setOf(
            "webm",
            "opus",
            "ogg",
            "m4a",
            "mp4",
            "mp3",
            "flac",
            "wav",
            "aac",
        )
    }
}
