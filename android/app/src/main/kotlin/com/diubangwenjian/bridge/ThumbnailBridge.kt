package com.diubangwenjian.bridge

import android.graphics.Bitmap
import android.media.ThumbnailUtils
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.util.Size
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/// 文件路径缩略图：图片 BitmapFactory 采样；视频 ThumbnailUtils。
/// 解码在后台线程，避免旧机主线程整图压力。
object ThumbnailBridge {
    private const val CHANNEL = "com.diubangwenjian/thumbnail"
    private val mainHandler = Handler(Looper.getMainLooper())
    private val worker = Executors.newFixedThreadPool(2)

    private val imageExt = setOf(
        "jpg", "jpeg", "png", "webp", "gif", "bmp", "heic", "heif",
    )
    private val videoExt = setOf(
        "mp4", "mkv", "webm", "mov", "3gp", "avi",
    )

    fun runOffMain(block: () -> Unit) {
        worker.execute(block)
    }

    fun postMain(block: () -> Unit) {
        mainHandler.post(block)
    }

    fun register(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "loadThumbnail", "loadImageThumbnail" -> {
                        val path = call.argument<String>("path")
                        val maxPx = call.argument<Int>("maxPx") ?: 256
                        if (path.isNullOrBlank()) {
                            result.error("bad_args", "path required", null)
                            return@setMethodCallHandler
                        }
                        runOffMain {
                            try {
                                val bytes = loadThumb(path, maxPx)
                                postMain { result.success(bytes) }
                            } catch (e: Exception) {
                                postMain {
                                    result.error("thumb_failed", e.message, null)
                                }
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun loadThumb(path: String, maxPx: Int): ByteArray? {
        val file = File(path)
        if (!file.exists()) return null
        val ext = file.extension.lowercase()
        val limit = maxPx.coerceAtLeast(32)
        return when {
            imageExt.contains(ext) -> BitmapThumbCodec.jpegFromFile(path, limit)
            videoExt.contains(ext) -> loadVideoThumb(file, path, limit)
            else -> {
                // 无扩展名时先尝试图片采样，再尝试视频。
                BitmapThumbCodec.jpegFromFile(path, limit)
                    ?: loadVideoThumb(file, path, limit)
            }
        }
    }

    private fun loadVideoThumb(file: File, path: String, maxPx: Int): ByteArray? {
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
        return BitmapThumbCodec.jpegFromBitmap(bitmap, maxPx)
    }
}
