package com.diubangwenjian.bridge

import android.graphics.Bitmap
import android.media.ThumbnailUtils
import android.os.Build
import android.provider.MediaStore
import android.util.Size
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File

/// 视频缩略图：优先 ContentResolver.loadThumbnail / ThumbnailUtils。
object ThumbnailBridge {
    private const val CHANNEL = "com.diubangwenjian/thumbnail"

    fun register(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "loadThumbnail" -> {
                        val path = call.argument<String>("path")
                        val maxPx = call.argument<Int>("maxPx") ?: 256
                        if (path.isNullOrBlank()) {
                            result.error("bad_args", "path required", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val bytes = loadThumb(path, maxPx)
                            if (bytes == null) {
                                result.success(null)
                            } else {
                                result.success(bytes)
                            }
                        } catch (e: Exception) {
                            result.error("thumb_failed", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun loadThumb(path: String, maxPx: Int): ByteArray? {
        val file = File(path)
        if (!file.exists()) return null
        val bitmap: Bitmap? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            ThumbnailUtils.createVideoThumbnail(
                file,
                Size(maxPx, maxPx),
                null,
            )
        } else {
            @Suppress("DEPRECATION")
            ThumbnailUtils.createVideoThumbnail(
                path,
                MediaStore.Images.Thumbnails.MINI_KIND,
            )
        }
        if (bitmap == null) return null
        val stream = ByteArrayOutputStream()
        bitmap.compress(Bitmap.CompressFormat.JPEG, 82, stream)
        bitmap.recycle()
        return stream.toByteArray()
    }
}
