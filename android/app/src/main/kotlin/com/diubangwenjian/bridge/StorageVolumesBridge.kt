package com.diubangwenjian.bridge

import android.content.Context
import android.os.Build
import android.os.Environment
import android.os.storage.StorageManager
import android.os.storage.StorageVolume
import com.diubangwenjian.WenJianApplication
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/// 枚举本机挂载卷（内置 + OTG/SD），供共享根切换 UI 快速点选。
object StorageVolumesBridge {

    private const val CHANNEL = "com.diubangwenjian/storage_volumes"

    fun register(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "listVolumes" -> result.success(listVolumes())
                    else -> result.notImplemented()
                }
            }
    }

    private fun listVolumes(): List<Map<String, Any?>> {
        val ctx = WenJianApplication.appContext ?: return emptyList()
        val sm = ctx.getSystemService(Context.STORAGE_SERVICE) as? StorageManager
            ?: return emptyList()
        val out = ArrayList<Map<String, Any?>>()
        for (vol in sm.storageVolumes) {
            val path = volumePath(vol)?.absolutePath ?: continue
            val state = vol.state ?: Environment.MEDIA_UNKNOWN
            if (state != Environment.MEDIA_MOUNTED &&
                state != Environment.MEDIA_MOUNTED_READ_ONLY
            ) {
                continue
            }
            out.add(
                mapOf(
                    "path" to path,
                    "description" to (vol.getDescription(ctx) ?: path),
                    "isPrimary" to vol.isPrimary,
                    "isRemovable" to vol.isRemovable,
                    "state" to state,
                    "writable" to (state == Environment.MEDIA_MOUNTED),
                ),
            )
        }
        return out
    }

    private fun volumePath(vol: StorageVolume): File? {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            return vol.directory
        }
        return try {
            val m = StorageVolume::class.java.getMethod("getPathFile")
            m.invoke(vol) as? File
        } catch (_: Exception) {
            try {
                val m = StorageVolume::class.java.getMethod("getPath")
                File(m.invoke(vol) as String)
            } catch (_: Exception) {
                null
            }
        }
    }
}
