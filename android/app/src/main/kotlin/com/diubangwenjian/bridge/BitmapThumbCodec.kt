package com.diubangwenjian.bridge

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.system.Os
import android.system.OsConstants
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileDescriptor
import kotlin.math.max
import kotlin.math.roundToInt

/// 按 maxPx 采样解码，避免旧机（API&lt;29）整图像素进内存。
object BitmapThumbCodec {
    fun jpegFromFile(path: String, maxPx: Int, quality: Int = 82): ByteArray? {
        val file = File(path)
        if (!file.isFile || !file.exists()) return null
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(path, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
        val opts = BitmapFactory.Options().apply {
            inSampleSize = sampleSizeFor(bounds.outWidth, bounds.outHeight, maxPx)
            inPreferredConfig = Bitmap.Config.ARGB_8888
        }
        val decoded = BitmapFactory.decodeFile(path, opts) ?: return null
        return encodeScaledJpeg(decoded, maxPx, quality)
    }

    fun jpegFromUri(context: Context, uri: Uri, maxPx: Int, quality: Int = 82): ByteArray? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        // inJustDecodeBounds 时 decodeStream 返回 null 是正常的，不能写成
        // open?.use { decode... } ?: return null，否则会误判为打开失败。
        val open1 = context.contentResolver.openInputStream(uri) ?: return null
        open1.use { stream ->
            BitmapFactory.decodeStream(stream, null, bounds)
        }
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
        val opts = BitmapFactory.Options().apply {
            inSampleSize = sampleSizeFor(bounds.outWidth, bounds.outHeight, maxPx)
            inPreferredConfig = Bitmap.Config.ARGB_8888
        }
        val open2 = context.contentResolver.openInputStream(uri) ?: return null
        val decoded = open2.use { stream ->
            BitmapFactory.decodeStream(stream, null, opts)
        } ?: return null
        return encodeScaledJpeg(decoded, maxPx, quality)
    }

    /** 同一 FileDescriptor 上先 bounds 再 seek(0) 解码，避免 URI 双开流。 */
    fun jpegFromFd(fd: FileDescriptor, maxPx: Int, quality: Int = 82): ByteArray? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFileDescriptor(fd, null, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
        try {
            Os.lseek(fd, 0, OsConstants.SEEK_SET)
        } catch (_: Exception) {
            return null
        }
        val opts = BitmapFactory.Options().apply {
            inSampleSize = sampleSizeFor(bounds.outWidth, bounds.outHeight, maxPx)
            inPreferredConfig = Bitmap.Config.ARGB_8888
        }
        val decoded = BitmapFactory.decodeFileDescriptor(fd, null, opts) ?: return null
        return encodeScaledJpeg(decoded, maxPx, quality)
    }

    fun jpegFromBitmap(source: Bitmap, maxPx: Int, quality: Int = 82): ByteArray {
        return encodeScaledJpeg(source, maxPx, quality)
    }

    fun sampleSizeFor(width: Int, height: Int, maxPx: Int): Int {
        val limit = maxPx.coerceAtLeast(32)
        var sample = 1
        var w = width
        var h = height
        while (w / 2 >= limit || h / 2 >= limit) {
            w /= 2
            h /= 2
            sample *= 2
        }
        return sample.coerceAtLeast(1)
    }

    private fun encodeScaledJpeg(source: Bitmap, maxPx: Int, quality: Int): ByteArray {
        val limit = maxPx.coerceAtLeast(32)
        val longest = max(source.width, source.height)
        val scaled: Bitmap =
            if (longest > limit) {
                val ratio = limit.toFloat() / longest.toFloat()
                val w = (source.width * ratio).roundToInt().coerceAtLeast(1)
                val h = (source.height * ratio).roundToInt().coerceAtLeast(1)
                val out = Bitmap.createScaledBitmap(source, w, h, true)
                if (out !== source) source.recycle()
                out
            } else {
                source
            }
        val stream = ByteArrayOutputStream()
        scaled.compress(Bitmap.CompressFormat.JPEG, quality.coerceIn(50, 95), stream)
        scaled.recycle()
        return stream.toByteArray()
    }
}
