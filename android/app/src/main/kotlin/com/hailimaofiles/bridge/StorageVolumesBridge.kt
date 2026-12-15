package com.hailimaofiles.bridge

import android.content.Context
import android.os.Build
import android.os.Environment
import android.os.storage.StorageManager
import android.os.storage.StorageVolume
import com.hailimaofiles.HailimaoApplication
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/// 枚举本机挂载卷（内置 + OTG/SD），供共享根切换 UI 快速点选。
///
/// 部分 OEM（如一加 5）会把 USB 盘也标成 [StorageVolume.isPrimary]=true，
/// 违反「有且仅有一个 primary」约定。上报给 Dart 时以
/// [StorageManager.getPrimaryStorageVolume] 路径为准纠正。
object StorageVolumesBridge {

    private const val CHANNEL = "com.hailimaofiles/storage_volumes"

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
        val ctx = HailimaoApplication.appContext ?: return emptyList()
        val sm = ctx.getSystemService(Context.STORAGE_SERVICE) as? StorageManager
            ?: return emptyList()
        val canonicalPath = canonicalPrimaryPath(sm)
        val out = ArrayList<Map<String, Any?>>()
        for (vol in sm.storageVolumes) {
            val path = volumePath(vol)?.absolutePath ?: continue
            val state = vol.state ?: Environment.MEDIA_UNKNOWN
            if (state != Environment.MEDIA_MOUNTED &&
                state != Environment.MEDIA_MOUNTED_READ_ONLY
            ) {
                continue
            }
            val normalized = normalizePath(path)
            val isCanonicalPrimary = when {
                canonicalPath != null ->
                    pathsEqual(normalized, canonicalPath)
                // 回退：路径落在 emulated 主共享存储，或「primary 且不可移除」
                else ->
                    isEmulatedSharedPath(normalized) ||
                        (vol.isPrimary && !vol.isRemovable)
            }
            out.add(
                mapOf(
                    "path" to path,
                    "description" to (vol.getDescription(ctx) ?: path),
                    "isPrimary" to isCanonicalPrimary,
                    "isRemovable" to vol.isRemovable,
                    "isEmulated" to vol.isEmulated,
                    "state" to state,
                    "writable" to (state == Environment.MEDIA_MOUNTED),
                ),
            )
        }
        return out
    }

    /** 权威主卷路径；API 24+ 有 [StorageManager.getPrimaryStorageVolume]。 */
    private fun canonicalPrimaryPath(sm: StorageManager): String? {
        return try {
            val primary = sm.primaryStorageVolume
            volumePath(primary)?.absolutePath?.let { normalizePath(it) }
        } catch (_: Exception) {
            null
        }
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

    private fun normalizePath(path: String): String =
        path.trim().replace('\\', '/').trimEnd('/')

    private fun pathsEqual(a: String, b: String): Boolean =
        a.equals(b, ignoreCase = false)

    private fun isEmulatedSharedPath(normalized: String): Boolean =
        normalized == "/storage/emulated/0" ||
            normalized.startsWith("/storage/emulated/0/")
}
