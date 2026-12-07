package com.attentionlens.attention_lens

import android.content.ClipData
import android.content.ContentResolver
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.OpenableColumns
import androidx.core.content.FileProvider
import androidx.core.content.pm.PackageInfoCompat
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.nio.charset.StandardCharsets
import java.util.Locale
import java.util.TimeZone

/**
 * Native storage helper for Attention Lens v1.2 export/import:
 * - Android 10+ (API 29+): MediaStore.Downloads (scoped storage, zero broad storage permission)
 * - Android 9 and below (API <= 28): public Environment.DIRECTORY_DOWNLOADS + FileProvider URI
 * - Collision avoidance: never overwrites existing files (_1, _2, ...)
 * - Open & Share: FLAG_GRANT_READ_URI_PERMISSION URIs via ACTION_VIEW / ACTION_SEND
 * - Import: Storage Access Framework (ACTION_OPEN_DOCUMENT) UTF-8 reader
 */
object ExportStorageHelper {

    private const val MIME_JSON = "application/json"
    private const val MAX_IMPORT_BYTES = 50 * 1024 * 1024 // 50 MB safety bound

    data class ExportFileResult(
        val uri: String,
        val fileName: String,
        val displayPath: String,
        val bytesWritten: Int,
        val filePath: String? = null,
    ) {
        fun toMap(): Map<String, Any?> = mapOf(
            "uri" to uri,
            "fileName" to fileName,
            "displayPath" to displayPath,
            "mimeType" to MIME_JSON,
            "bytesWritten" to bytesWritten,
            "filePath" to filePath,
        )
    }

    fun sanitizeFileName(rawName: String?): String {
        val trimmed = rawName?.trim()?.takeIf { it.isNotEmpty() }
            ?: "attention_lens_export.json"
        val safe = trimmed.replace(Regex("[^A-Za-z0-9._-]"), "_")
        return if (safe.lowercase(Locale.US).endsWith(".json")) {
            safe
        } else {
            "$safe.json"
        }
    }

    fun saveToDownloads(
        context: Context,
        jsonContent: String,
        requestedFileName: String,
    ): ExportFileResult {
        val cleanName = sanitizeFileName(requestedFileName)
        val dotIndex = cleanName.lastIndexOf('.')
        val stem = if (dotIndex > 0) cleanName.substring(0, dotIndex) else cleanName
        val ext = if (dotIndex > 0) cleanName.substring(dotIndex) else ".json"
        val bytes = jsonContent.toByteArray(StandardCharsets.UTF_8)

        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            saveViaMediaStore(context, stem, ext, bytes)
        } else {
            saveViaLegacyDownloads(context, stem, ext, bytes)
        }
    }

    @androidx.annotation.RequiresApi(Build.VERSION_CODES.Q)
    private fun saveViaMediaStore(
        context: Context,
        stem: String,
        ext: String,
        bytes: ByteArray,
    ): ExportFileResult {
        val resolver = context.contentResolver
        val existingNames = queryExistingDownloadNames(resolver, stem, ext)
        val candidateName = pickUniqueName(stem, ext) { name ->
            existingNames.contains(name.lowercase(Locale.US))
        }

        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, candidateName)
            put(MediaStore.MediaColumns.MIME_TYPE, MIME_JSON)
            put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS)
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }

        val collection = MediaStore.Downloads.EXTERNAL_CONTENT_URI
        val itemUri = resolver.insert(collection, values)
            ?: throw IllegalStateException("Could not create MediaStore Downloads entry")

        try {
            resolver.openOutputStream(itemUri, "w")?.use { os ->
                os.write(bytes)
                os.flush()
            } ?: throw IllegalStateException("Could not open Downloads output stream")

            val publish = ContentValues().apply {
                put(MediaStore.MediaColumns.IS_PENDING, 0)
            }
            resolver.update(itemUri, publish, null, null)

            val actualName = resolveDisplayName(resolver, itemUri) ?: candidateName
            return ExportFileResult(
                uri = itemUri.toString(),
                fileName = actualName,
                displayPath = "Downloads/$actualName",
                bytesWritten = bytes.size,
                filePath = null,
            )
        } catch (e: Exception) {
            try {
                resolver.delete(itemUri, null, null)
            } catch (_: Exception) {
            }
            throw e
        }
    }

    @androidx.annotation.RequiresApi(Build.VERSION_CODES.Q)
    private fun queryExistingDownloadNames(
        resolver: ContentResolver,
        stem: String,
        ext: String,
    ): Set<String> {
        val names = HashSet<String>()
        var cursor: android.database.Cursor? = null
        try {
            val projection = arrayOf(MediaStore.MediaColumns.DISPLAY_NAME)
            val selection = "${MediaStore.MediaColumns.DISPLAY_NAME} LIKE ?"
            val selectionArgs = arrayOf("$stem%$ext")
            cursor = resolver.query(
                MediaStore.Downloads.EXTERNAL_CONTENT_URI,
                projection,
                selection,
                selectionArgs,
                null
            )
            if (cursor != null) {
                val idx = cursor.getColumnIndex(MediaStore.MediaColumns.DISPLAY_NAME)
                if (idx >= 0) {
                    while (cursor.moveToNext()) {
                        cursor.getString(idx)?.let { names.add(it.lowercase(Locale.US)) }
                    }
                }
            }
        } catch (_: Exception) {
            // Best-effort query; MediaStore insert still enforces uniqueness cleanly.
        } finally {
            try {
                cursor?.close()
            } catch (_: Exception) {
            }
        }
        return names
    }

    @Suppress("DEPRECATION")
    private fun saveViaLegacyDownloads(
        context: Context,
        stem: String,
        ext: String,
        bytes: ByteArray,
    ): ExportFileResult {
        val downloadsDir = Environment.getExternalStoragePublicDirectory(
            Environment.DIRECTORY_DOWNLOADS
        )
        if (!downloadsDir.exists() && !downloadsDir.mkdirs()) {
            throw IllegalStateException("Could not create Downloads directory")
        }

        val candidateName = pickUniqueName(stem, ext) { name ->
            File(downloadsDir, name).exists()
        }
        val outFile = File(downloadsDir, candidateName)
        FileOutputStream(outFile).use { fos ->
            fos.write(bytes)
            fos.flush()
        }

        MediaScannerConnection.scanFile(
            context,
            arrayOf(outFile.absolutePath),
            arrayOf(MIME_JSON),
            null
        )

        val contentUri = FileProvider.getUriForFile(
            context,
            "${context.packageName}.fileprovider",
            outFile
        )

        return ExportFileResult(
            uri = contentUri.toString(),
            fileName = outFile.name,
            displayPath = "Downloads/${outFile.name}",
            bytesWritten = bytes.size,
            filePath = outFile.absolutePath,
        )
    }

    private fun pickUniqueName(
        stem: String,
        ext: String,
        exists: (String) -> Boolean,
    ): String {
        val first = "$stem$ext"
        if (!exists(first)) return first
        for (counter in 1..999) {
            val candidate = "${stem}_$counter$ext"
            if (!exists(candidate)) return candidate
        }
        return "${stem}_${System.currentTimeMillis()}$ext"
    }

    fun openExportedFile(context: Context, uriString: String, mimeType: String?): Boolean {
        val uri = Uri.parse(uriString)
        val type = mimeType?.takeIf { it.isNotBlank() } ?: MIME_JSON

        val directIntent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, type)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        val pm = context.packageManager
        if (directIntent.resolveActivity(pm) != null) {
            val chooser = Intent.createChooser(directIntent, "Open export with").apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            context.startActivity(chooser)
            return true
        }

        // Fallback to text/plain so text/code editors can view formatted JSON.
        val textIntent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "text/plain")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        if (textIntent.resolveActivity(pm) != null) {
            val chooser = Intent.createChooser(textIntent, "Open JSON export").apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            context.startActivity(chooser)
            return true
        }
        return false
    }

    fun shareExportedFile(
        context: Context,
        uriString: String,
        mimeType: String?,
        fileName: String?,
    ) {
        val uri = Uri.parse(uriString)
        val type = mimeType?.takeIf { it.isNotBlank() } ?: MIME_JSON
        val sendIntent = Intent(Intent.ACTION_SEND).apply {
            this.type = type
            putExtra(Intent.EXTRA_STREAM, uri)
            if (!fileName.isNullOrBlank()) {
                putExtra(Intent.EXTRA_SUBJECT, fileName)
            }
            clipData = ClipData.newUri(context.contentResolver, fileName ?: "export.json", uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        val chooser = Intent.createChooser(sendIntent, "Share Attention Lens export").apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        context.startActivity(chooser)
    }

    fun readJsonFromSafUri(context: Context, uri: Uri): Map<String, Any?> {
        val resolver = context.contentResolver
        val displayName = resolveDisplayName(resolver, uri) ?: (uri.lastPathSegment ?: "backup.json")
        val content = resolver.openInputStream(uri)?.use { input ->
            val buffer = ByteArrayOutputStream()
            val chunk = ByteArray(16 * 1024)
            var total = 0
            while (true) {
                val read = input.read(chunk)
                if (read <= 0) break
                total += read
                if (total > MAX_IMPORT_BYTES) {
                    throw IllegalArgumentException("Selected file exceeds 50 MB limit")
                }
                buffer.write(chunk, 0, read)
            }
            buffer.toString(StandardCharsets.UTF_8.name())
        } ?: throw IllegalStateException("Unable to read selected document")

        return mapOf(
            "uri" to uri.toString(),
            "fileName" to displayName,
            "content" to content,
            "byteLength" to content.toByteArray(StandardCharsets.UTF_8).size,
        )
    }

    private fun resolveDisplayName(resolver: ContentResolver, uri: Uri): String? {
        var cursor: android.database.Cursor? = null
        try {
            cursor = resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
            if (cursor != null && cursor.moveToFirst()) {
                val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (idx >= 0) return cursor.getString(idx)
            }
        } catch (_: Exception) {
        } finally {
            try {
                cursor?.close()
            } catch (_: Exception) {
            }
        }
        return null
    }

    fun getDeviceMetadata(context: Context): Map<String, Any?> {
        var versionName = "1.2.0"
        var versionCode = 1L
        try {
            val pkgInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                context.packageManager.getPackageInfo(
                    context.packageName,
                    android.content.pm.PackageManager.PackageInfoFlags.of(0)
                )
            } else {
                @Suppress("DEPRECATION")
                context.packageManager.getPackageInfo(context.packageName, 0)
            }
            versionName = pkgInfo.versionName ?: versionName
            versionCode = PackageInfoCompat.getLongVersionCode(pkgInfo)
        } catch (_: Exception) {
        }

        val manufacturer = Build.MANUFACTURER?.trim().orEmpty()
        val model = Build.MODEL?.trim().orEmpty()
        val fullModel = if (model.lowercase(Locale.US).startsWith(manufacturer.lowercase(Locale.US))) {
            model
        } else {
            "$manufacturer $model".trim()
        }

        val tz = TimeZone.getDefault()
        return mapOf(
            "deviceModel" to fullModel,
            "androidVersion" to (Build.VERSION.RELEASE ?: Build.VERSION.SDK_INT.toString()),
            "sdkInt" to Build.VERSION.SDK_INT,
            "appVersion" to versionName,
            "appVersionCode" to versionCode,
            "timezone" to tz.id,
            "timezoneOffsetMinutes" to (tz.getOffset(System.currentTimeMillis()) / 60_000),
            "locale" to Locale.getDefault().toLanguageTag(),
        )
    }
}
