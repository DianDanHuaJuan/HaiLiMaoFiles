package com.hailimaofiles.bridge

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
import com.hailimaofiles.HailimaoApplication
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream

/// MediaStore 图库桥：扁平列举图/视/音 + 读字节/缩略图/扫描/删除。
object MediaStoreBridge {
    private const val CHANNEL = "com.hailimaofiles/mediastore"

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
                        val path = call.argument<String>("path")
                        val maxPx = call.argument<Int>("maxPx") ?: 256
                        // 与 ThumbnailBridge 一致：后台解码，避免旧机主线程整图压力。
                        ThumbnailBridge.runOffMain {
                            try {
                                val bytes = loadThumbnailFromUri(uri, maxPx, path)
                                ThumbnailBridge.postMain { result.success(bytes) }
                            } catch (e: Exception) {
                                ThumbnailBridge.postMain {
                                    result.error("thumb_failed", e.message, null)
                                }
                            }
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
                    "saveImageToPublic" -> {
                        val fileName = call.argument<String>("fileName") ?: ""
                        val mime = call.argument<String>("mimeType") ?: "image/jpeg"
                        // 空 subdir = 直接落在 Pictures/，不套应用子目录。
                        val subdir = call.argument<String>("subdir") ?: ""
                        val bytes = call.argument<ByteArray>("bytes")
                        if (fileName.isBlank() || bytes == null || bytes.isEmpty()) {
                            result.success(false)
                        } else {
                            try {
                                result.success(
                                    saveImageToPublic(fileName, mime, subdir, bytes),
                                )
                            } catch (e: Exception) {
                                result.error("save_failed", e.message, null)
                            }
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
                    else -> result.notImplemented()
                }
            }
    }

    private fun appContext(): Context =
        HailimaoApplication.appContext
            ?: throw IllegalStateException("app context missing")

    private fun queryMediaFiles(contentUri: Uri, type: String): List<Map<String, Any?>> {
        val results = mutableListOf<Map<String, Any?>>()
        // 旧机（API<29）Audio 等表可能没有 BUCKET_DISPLAY_NAME；投影里带上会导致整次 query 失败。
        // 先用核心列查询，bucket 作为可选列单独取。
        val projection = arrayOf(
            MediaStore.MediaColumns._ID,
            MediaStore.MediaColumns.DISPLAY_NAME,
            MediaStore.MediaColumns.DATA,
            MediaStore.MediaColumns.SIZE,
            MediaStore.MediaColumns.MIME_TYPE,
            MediaStore.MediaColumns.DATE_MODIFIED,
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
                            "bucketDisplayName" to "",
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

    /**
     * 写入系统公共 Pictures（或 Download）子目录，便于图库收录；
     * 不依赖 App 当前共享根（用户可能改到外置盘）。
     */
    private fun saveImageToPublic(
        fileName: String,
        mimeType: String,
        subdir: String,
        bytes: ByteArray,
    ): Boolean {
        val safeName = fileName.substringAfterLast('/').ifBlank { "image.jpg" }
        val folder = subdir.trim().trim('/')
        val resolver = appContext().contentResolver
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val relative = if (folder.isEmpty()) {
                Environment.DIRECTORY_PICTURES
            } else {
                "${Environment.DIRECTORY_PICTURES}/$folder"
            }
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, safeName)
                put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
                put(MediaStore.MediaColumns.RELATIVE_PATH, relative)
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
            val uri = resolver.insert(
                MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                values,
            ) ?: return false
            return try {
                resolver.openOutputStream(uri)?.use { it.write(bytes) }
                    ?: return false
                values.clear()
                values.put(MediaStore.MediaColumns.IS_PENDING, 0)
                resolver.update(uri, values, null, null)
                true
            } catch (_: Exception) {
                try {
                    resolver.delete(uri, null, null)
                } catch (_: Exception) {
                }
                false
            }
        }
        @Suppress("DEPRECATION")
        val pictures = Environment.getExternalStoragePublicDirectory(
            Environment.DIRECTORY_PICTURES,
        )
        val dir = if (folder.isEmpty()) pictures else File(pictures, folder)
        if (!dir.exists() && !dir.mkdirs()) return false
        val outFile = File(dir, safeName)
        return try {
            FileOutputStream(outFile).use { it.write(bytes) }
            MediaScannerConnection.scanFile(
                appContext(),
                arrayOf(outFile.absolutePath),
                arrayOf(mimeType),
                null,
            )
            true
        } catch (_: Exception) {
            false
        }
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

    private fun loadThumbnailFromUri(
        uriString: String,
        maxPx: Int,
        absolutePath: String? = null,
    ): ByteArray? {
        val uri = Uri.parse(uriString)
        val limit = maxPx.coerceAtLeast(32)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val bitmap =
                appContext().contentResolver.loadThumbnail(uri, Size(limit, limit), null)
                    ?: return null
            // 只把系统/框架生成的位图编码后交给本 App；不写回 MediaStore。
            return BitmapThumbCodec.jpegFromBitmap(bitmap, limit)
        }
        val mime = appContext().contentResolver.getType(uri)?.lowercase().orEmpty()
        if (mime.startsWith("video/")) {
            val retriever = MediaMetadataRetriever()
            val frame: Bitmap? =
                try {
                    retriever.setDataSource(appContext(), uri)
                    retriever.frameAtTime
                } finally {
                    retriever.release()
                }
            if (frame == null) return null
            return BitmapThumbCodec.jpegFromBitmap(frame, limit)
        }
        // API<29 图片：优先 PFD，再 DATA 路径，最后 URI 双开流。
        try {
            val pfd = appContext().contentResolver.openFileDescriptor(uri, "r")
            val fromPfd =
                pfd?.use { desc ->
                    BitmapThumbCodec.jpegFromFd(desc.fileDescriptor, limit)
                }
            if (fromPfd != null && fromPfd.isNotEmpty()) return fromPfd
        } catch (_: Exception) {
        }
        val path = absolutePath?.trim().orEmpty()
        if (path.isNotEmpty()) {
            val fromFile = BitmapThumbCodec.jpegFromFile(path, limit)
            if (fromFile != null && fromFile.isNotEmpty()) return fromFile
        }
        return BitmapThumbCodec.jpegFromUri(appContext(), uri, limit)
    }
}
