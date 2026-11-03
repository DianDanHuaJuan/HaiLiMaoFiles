package com.diubangwenjian.bridge

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.ParcelFileDescriptor
import android.provider.MediaStore
import android.util.Size
import androidx.core.content.ContextCompat
import com.diubangwenjian.WenJianApplication
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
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
                    "diagThumbnailFromUri" -> {
                        val uri = call.argument<String>("uri") ?: ""
                        val path = call.argument<String>("path")
                        val maxPx = call.argument<Int>("maxPx") ?: 256
                        ThumbnailBridge.runOffMain {
                            val report = diagThumbnailFromUri(uri, path, maxPx)
                            ThumbnailBridge.postMain { result.success(report) }
                        }
                    }
                    "diagMediaStoreQuery" -> {
                        ThumbnailBridge.runOffMain {
                            val report = diagMediaStoreQuery()
                            ThumbnailBridge.postMain { result.success(report) }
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
                    else -> result.notImplemented()
                }
            }
    }

    private fun appContext(): Context =
        WenJianApplication.appContext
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

    /** 无 USB：把权限 + cursor 空/异常拆开，避免 listAll 吞错后只剩 count=0。 */
    private fun diagMediaStoreQuery(): Map<String, Any?> {
        val ctx = appContext()
        val readExt = ContextCompat.checkSelfPermission(
            ctx,
            Manifest.permission.READ_EXTERNAL_STORAGE,
        ) == PackageManager.PERMISSION_GRANTED
        val writeExt = ContextCompat.checkSelfPermission(
            ctx,
            Manifest.permission.WRITE_EXTERNAL_STORAGE,
        ) == PackageManager.PERMISSION_GRANTED
        val out = linkedMapOf<String, Any?>(
            "sdk" to Build.VERSION.SDK_INT,
            "release" to Build.VERSION.RELEASE,
            "read_external" to readExt,
            "write_external" to writeExt,
        )
        out["images"] = diagOneQuery(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, "image")
        out["videos"] = diagOneQuery(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, "video")
        out["audio"] = diagOneQuery(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, "audio")
        return out
    }

    private fun diagOneQuery(contentUri: Uri, type: String): Map<String, Any?> {
        val detail = linkedMapOf<String, Any?>(
            "type" to type,
            "uri" to contentUri.toString(),
        )
        val projectionCore = arrayOf(
            MediaStore.MediaColumns._ID,
            MediaStore.MediaColumns.DISPLAY_NAME,
            MediaStore.MediaColumns.DATA,
            MediaStore.MediaColumns.SIZE,
            MediaStore.MediaColumns.MIME_TYPE,
            MediaStore.MediaColumns.DATE_MODIFIED,
        )
        val projectionWithBucket = projectionCore + MediaStore.MediaColumns.BUCKET_DISPLAY_NAME
        // 先试带 bucket（旧生产路径），再试无 bucket。
        for ((label, projection) in listOf(
            "with_bucket" to projectionWithBucket,
            "core" to projectionCore,
        )) {
            var cursor: android.database.Cursor? = null
            try {
                cursor = appContext().contentResolver.query(
                    contentUri,
                    projection,
                    null,
                    null,
                    "${MediaStore.MediaColumns.DATE_MODIFIED} DESC",
                )
                detail["${label}_cursor_null"] = cursor == null
                if (cursor == null) continue
                var raw = 0
                var sizeOk = 0
                var sampleName = ""
                var samplePath = ""
                val sizeIdx = cursor.getColumnIndex(MediaStore.MediaColumns.SIZE)
                val nameIdx = cursor.getColumnIndex(MediaStore.MediaColumns.DISPLAY_NAME)
                val dataIdx = cursor.getColumnIndex(MediaStore.MediaColumns.DATA)
                while (cursor.moveToNext()) {
                    raw++
                    val size = if (sizeIdx >= 0) cursor.getLong(sizeIdx) else -1L
                    if (size > 0L) {
                        sizeOk++
                        if (sampleName.isEmpty()) {
                            sampleName = if (nameIdx >= 0) cursor.getString(nameIdx) ?: "" else ""
                            samplePath = if (dataIdx >= 0) cursor.getString(dataIdx) ?: "" else ""
                        }
                    }
                }
                detail["${label}_raw"] = raw
                detail["${label}_size_gt0"] = sizeOk
                detail["${label}_sample"] = sampleName
                detail["${label}_sample_path"] = samplePath
                detail["${label}_error"] = ""
            } catch (e: Exception) {
                detail["${label}_error"] = "${e.javaClass.simpleName}: ${e.message}"
            } finally {
                cursor?.close()
            }
        }
        return detail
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
        // API<29 图片：优先 PFD（诊断确认 MIX1 上可靠），再 DATA 路径，最后 URI 双开流。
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

    /**
     * 无 USB 排障：逐步探测 URI 缩略图失败点（双开流 / PFD / DATA 路径）。
     * 返回 Map，由诊断页写入报告文件。
     */
    private fun diagThumbnailFromUri(
        uriString: String,
        absolutePath: String?,
        maxPx: Int,
    ): Map<String, Any?> {
        val out = linkedMapOf<String, Any?>(
            "sdk" to Build.VERSION.SDK_INT,
            "uri" to uriString,
            "path" to (absolutePath ?: ""),
            "maxPx" to maxPx,
        )
        if (uriString.isBlank()) {
            out["fail"] = "empty_uri"
            return out
        }
        val uri = Uri.parse(uriString)
        val resolver = appContext().contentResolver
        val limit = maxPx.coerceAtLeast(32)
        try {
            out["mime"] = resolver.getType(uri)
        } catch (e: Exception) {
            out["mime_error"] = e.message
        }

        // 1) 生产路径
        try {
            val bytes = loadThumbnailFromUri(uriString, limit, absolutePath)
            out["prod_ok"] = bytes != null && bytes.isNotEmpty()
            out["prod_bytes"] = bytes?.size ?: 0
        } catch (e: Exception) {
            out["prod_ok"] = false
            out["prod_error"] = "${e.javaClass.simpleName}: ${e.message}"
        }

        // 2) API<29：拆开双次 openInputStream
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            try {
                val bounds = android.graphics.BitmapFactory.Options().apply {
                    inJustDecodeBounds = true
                }
                val open1 = resolver.openInputStream(uri)
                out["open1_null"] = open1 == null
                open1?.use { stream ->
                    android.graphics.BitmapFactory.decodeStream(stream, null, bounds)
                }
                out["bounds_w"] = bounds.outWidth
                out["bounds_h"] = bounds.outHeight
                out["bounds_mime"] = bounds.outMimeType

                val sample =
                    BitmapThumbCodec.sampleSizeFor(bounds.outWidth, bounds.outHeight, limit)
                out["sample"] = sample
                val opts = android.graphics.BitmapFactory.Options().apply {
                    inSampleSize = sample
                    inPreferredConfig = android.graphics.Bitmap.Config.ARGB_8888
                }
                val open2 = resolver.openInputStream(uri)
                out["open2_null"] = open2 == null
                val decoded = open2?.use { stream ->
                    android.graphics.BitmapFactory.decodeStream(stream, null, opts)
                }
                out["decode2_null"] = decoded == null
                out["decode2_w"] = decoded?.width ?: 0
                out["decode2_h"] = decoded?.height ?: 0
                decoded?.recycle()
            } catch (e: Exception) {
                out["double_open_error"] = "${e.javaClass.simpleName}: ${e.message}"
            }

            // 3) 单次 PFD 解码（候选修复路径）
            try {
                val pfd = resolver.openFileDescriptor(uri, "r")
                out["pfd_null"] = pfd == null
                val fromPfd =
                    pfd?.use { desc ->
                        BitmapThumbCodec.jpegFromFd(desc.fileDescriptor, limit)
                    }
                out["pfd_ok"] = fromPfd != null && fromPfd.isNotEmpty()
                out["pfd_bytes"] = fromPfd?.size ?: 0
            } catch (e: Exception) {
                out["pfd_error"] = "${e.javaClass.simpleName}: ${e.message}"
            }
        }

        // 4) DATA 绝对路径回退
        val path = absolutePath?.trim().orEmpty()
        if (path.isNotEmpty()) {
            try {
                val file = File(path)
                out["path_exists"] = file.exists()
                out["path_len"] = if (file.exists()) file.length() else -1
                val fromFile = BitmapThumbCodec.jpegFromFile(path, limit)
                out["file_ok"] = fromFile != null && fromFile.isNotEmpty()
                out["file_bytes"] = fromFile?.size ?: 0
            } catch (e: Exception) {
                out["file_error"] = "${e.javaClass.simpleName}: ${e.message}"
            }
        } else {
            out["path_exists"] = false
            out["path_note"] = "empty_DATA"
        }
        return out
    }
}
