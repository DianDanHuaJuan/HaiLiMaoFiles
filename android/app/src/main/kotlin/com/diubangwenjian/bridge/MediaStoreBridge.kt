package com.diubangwenjian.bridge

import android.content.ContentValues
import android.content.Context
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.ParcelFileDescriptor
import android.provider.MediaStore
import android.util.Size
import com.diubangwenjian.WenJianApplication
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileInputStream

/// MediaStore 图库桥：扁平列举图/视/音 + 读字节/缩略图/扫描/删除。
object MediaStoreBridge {
    private const val CHANNEL = "com.diubangwenjian/mediastore"

    fun register(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "queryImages" -> {
                        result.success(
                            queryMediaFiles(
                                MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                                "image",
                            ),
                        )
                    }
                    "queryVideos" -> {
                        result.success(
                            queryMediaFiles(
                                MediaStore.Video.Media.EXTERNAL_CONTENT_URI,
                                "video",
                            ),
                        )
                    }
                    "queryAudio" -> {
                        result.success(
                            queryMediaFiles(
                                MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
                                "audio",
                            ),
                        )
                    }
                    "readMediaFile" -> {
                        val uri = call.argument<String>("uri") ?: ""
                        val rangeStart = call.argument<Number>("rangeStart")?.toLong()
                        val rangeEnd = call.argument<Number>("rangeEnd")?.toLong()
                        result.success(readMediaFile(uri, rangeStart, rangeEnd))
                    }
                    "loadThumbnailFromUri" -> {
                        val uri = call.argument<String>("uri") ?: ""
                        val maxPx = call.argument<Int>("maxPx") ?: 256
                        try {
                            result.success(loadThumbnailFromUri(uri, maxPx))
                        } catch (e: Exception) {
                            result.error("thumb_failed", e.message, null)
                        }
                    }
                    "scanPath" -> {
                        val path = call.argument<String>("path") ?: ""
                        val mime = call.argument<String>("mimeType")
                        if (path.isEmpty()) {
                            result.success(false)
                        } else {
                            scanPath(path, mime) { ok -> result.success(ok) }
                        }
                    }
                    "deleteMedia" -> {
                        val uri = call.argument<String>("uri") ?: ""
                        val path = call.argument<String>("path")
                        try {
                            result.success(deleteMedia(uri, path))
                        } catch (e: Exception) {
                            result.error("delete_failed", e.message, null)
                        }
                    }
                    "saveToGallery" -> {
                        val path = call.argument<String>("path") ?: ""
                        val displayName = call.argument<String>("displayName") ?: ""
                        val mime = call.argument<String>("mimeType")
                        try {
                            result.success(saveToGallery(path, displayName, mime))
                        } catch (e: Exception) {
                            result.error("save_failed", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun appContext(): Context =
        WenJianApplication.appContext
            ?: throw IllegalStateException("app context missing")

    private fun queryMediaFiles(contentUri: Uri, type: String): List<Map<String, Any?>> {
        val results = mutableListOf<Map<String, Any?>>()
        val projection = arrayOf(
            MediaStore.MediaColumns._ID,
            MediaStore.MediaColumns.DISPLAY_NAME,
            MediaStore.MediaColumns.DATA,
            MediaStore.MediaColumns.SIZE,
            MediaStore.MediaColumns.MIME_TYPE,
            MediaStore.MediaColumns.DATE_MODIFIED,
            MediaStore.MediaColumns.BUCKET_DISPLAY_NAME,
        )
        var cursor: android.database.Cursor? = null
        try {
            cursor = appContext().contentResolver.query(
                contentUri,
                projection,
                null,
                null,
                "${MediaStore.MediaColumns.DATE_MODIFIED} DESC",
            )
            cursor?.let {
                val idColumn = it.getColumnIndexOrThrow(MediaStore.MediaColumns._ID)
                val nameColumn = it.getColumnIndexOrThrow(MediaStore.MediaColumns.DISPLAY_NAME)
                val dataColumn = it.getColumnIndexOrThrow(MediaStore.MediaColumns.DATA)
                val sizeColumn = it.getColumnIndexOrThrow(MediaStore.MediaColumns.SIZE)
                val mimeColumn = it.getColumnIndexOrThrow(MediaStore.MediaColumns.MIME_TYPE)
                val dateColumn = it.getColumnIndexOrThrow(MediaStore.MediaColumns.DATE_MODIFIED)
                val bucketColumn =
                    it.getColumnIndexOrThrow(MediaStore.MediaColumns.BUCKET_DISPLAY_NAME)
                while (it.moveToNext()) {
                    val size = it.getLong(sizeColumn)
                    // 对齐原备份扫库：跳过空文件，避免占位项无缩略图。
                    if (size <= 0L) continue
                    val id = it.getLong(idColumn)
                    val data = it.getString(dataColumn) ?: ""
                    val contentUriString =
                        Uri.withAppendedPath(contentUri, id.toString()).toString()
                    results.add(
                        mapOf(
                            "id" to id.toString(),
                            "contentUri" to contentUriString,
                            "displayName" to (it.getString(nameColumn) ?: ""),
                            "absolutePath" to data,
                            "size" to size,
                            "mimeType" to (it.getString(mimeColumn) ?: ""),
                            "dateModified" to it.getLong(dateColumn) * 1000,
                            "mediaType" to type,
                            "bucketDisplayName" to (it.getString(bucketColumn) ?: ""),
                        ),
                    )
                }
            }
        } catch (_: Exception) {
        } finally {
            cursor?.close()
        }
        return results
    }

    private fun scanPath(path: String, mimeType: String?, callback: (Boolean) -> Unit) {
        try {
            val file = File(path)
            if (!file.exists()) {
                callback(false)
                return
            }
            MediaScannerConnection.scanFile(
                appContext(),
                arrayOf(path),
                if (mimeType.isNullOrBlank()) null else arrayOf(mimeType),
            ) { _, uri ->
                callback(uri != null)
            }
        } catch (_: Exception) {
            callback(false)
        }
    }

    private fun deleteMedia(uriString: String, absolutePath: String?): Boolean {
        val resolver = appContext().contentResolver
        var deleted = false
        if (uriString.isNotBlank()) {
            try {
                val uri = Uri.parse(uriString)
                val n = resolver.delete(uri, null, null)
                deleted = n > 0
            } catch (_: Exception) {
                deleted = false
            }
        }
        if (!deleted && !absolutePath.isNullOrBlank()) {
            try {
                val file = File(absolutePath)
                if (file.exists() && file.delete()) {
                    deleted = true
                    MediaScannerConnection.scanFile(
                        appContext(),
                        arrayOf(absolutePath),
                        null,
                        null,
                    )
                }
            } catch (_: Exception) {
            }
        }
        return deleted
    }

    private fun saveToGallery(
        absolutePath: String,
        displayName: String,
        mimeType: String?,
    ): String? {
        val src = File(absolutePath)
        if (!src.exists() || !src.isFile) return null
        val mime = mimeType?.takeIf { it.isNotBlank() } ?: "application/octet-stream"
        val name = displayName.ifBlank { src.name }
        val collection: Uri
        val relativePath: String
        when {
            mime.startsWith("image/") -> {
                collection = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
                } else {
                    MediaStore.Images.Media.EXTERNAL_CONTENT_URI
                }
                relativePath = Environment.DIRECTORY_PICTURES + "/DiuBang"
            }
            mime.startsWith("video/") -> {
                collection = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
                } else {
                    MediaStore.Video.Media.EXTERNAL_CONTENT_URI
                }
                relativePath = Environment.DIRECTORY_MOVIES + "/DiuBang"
            }
            mime.startsWith("audio/") -> {
                collection = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    MediaStore.Audio.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
                } else {
                    MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
                }
                relativePath = Environment.DIRECTORY_MUSIC + "/DiuBang"
            }
            else -> {
                collection = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    MediaStore.Downloads.EXTERNAL_CONTENT_URI
                } else {
                    MediaStore.Files.getContentUri("external")
                }
                relativePath = Environment.DIRECTORY_DOWNLOADS + "/DiuBang"
            }
        }
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, name)
            put(MediaStore.MediaColumns.MIME_TYPE, mime)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                put(MediaStore.MediaColumns.RELATIVE_PATH, relativePath)
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
        }
        val resolver = appContext().contentResolver
        val uri = resolver.insert(collection, values) ?: return null
        try {
            resolver.openOutputStream(uri)?.use { out ->
                FileInputStream(src).use { input -> input.copyTo(out) }
            } ?: run {
                resolver.delete(uri, null, null)
                return null
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                values.clear()
                values.put(MediaStore.MediaColumns.IS_PENDING, 0)
                resolver.update(uri, values, null, null)
            }
            return uri.toString()
        } catch (_: Exception) {
            try {
                resolver.delete(uri, null, null)
            } catch (_: Exception) {
            }
            return null
        }
    }

    private fun readMediaFile(
        uriString: String,
        rangeStart: Long?,
        rangeEnd: Long?,
    ): Map<String, Any?> {
        return try {
            val uri = Uri.parse(uriString)
            val pfd: ParcelFileDescriptor? =
                appContext().contentResolver.openFileDescriptor(uri, "r")
            pfd?.use {
                val totalSize = it.statSize
                val bytes: ByteArray =
                    if (rangeStart != null && rangeEnd != null) {
                        FileInputStream(it.fileDescriptor).use { input ->
                            input.channel.position(rangeStart)
                            val expected =
                                (rangeEnd - rangeStart + 1).coerceAtLeast(0).toInt()
                            val buf = ByteArray(expected)
                            var offset = 0
                            while (offset < expected) {
                                val n = input.read(buf, offset, expected - offset)
                                if (n <= 0) break
                                offset += n
                            }
                            if (offset < buf.size) buf.copyOf(offset) else buf
                        }
                    } else {
                        FileInputStream(it.fileDescriptor).use { input ->
                            input.readBytes()
                        }
                    }
                mapOf("bytes" to bytes.toList(), "totalSize" to totalSize)
            } ?: mapOf("bytes" to emptyList<Byte>(), "totalSize" to 0)
        } catch (_: Exception) {
            mapOf("bytes" to emptyList<Byte>(), "totalSize" to 0)
        }
    }

    private fun loadThumbnailFromUri(uriString: String, maxPx: Int): ByteArray? {
        val uri = Uri.parse(uriString)
        val bitmap: Bitmap? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            appContext().contentResolver.loadThumbnail(uri, Size(maxPx, maxPx), null)
        } else {
            val mime = appContext().contentResolver.getType(uri)?.lowercase().orEmpty()
            if (mime.startsWith("video/")) {
                val retriever = MediaMetadataRetriever()
                try {
                    retriever.setDataSource(appContext(), uri)
                    retriever.frameAtTime
                } finally {
                    retriever.release()
                }
            } else {
                appContext().contentResolver.openInputStream(uri)?.use { stream ->
                    android.graphics.BitmapFactory.decodeStream(stream)
                }
            }
        }
        if (bitmap == null) return null
        // 只把系统/框架生成的位图编码后交给本 App；不写回 MediaStore，
        // 也不改系统缩略图缓存。网格中心裁切在 Flutter 显示层做。
        val out = ByteArrayOutputStream()
        bitmap.compress(Bitmap.CompressFormat.JPEG, 82, out)
        bitmap.recycle()
        return out.toByteArray()
    }
}
