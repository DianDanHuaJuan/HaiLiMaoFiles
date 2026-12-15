package com.hailimaofiles.bridge

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Environment
import android.provider.DocumentsContract
import com.hailimaofiles.HailimaoApplication
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/// 用系统文件管理器打开指定绝对路径目录（设置页「打开当前文件夹」）。
object OpenFolderBridge {

    private const val CHANNEL = "com.hailimaofiles/open_folder"
    private const val DOC_AUTHORITY = "com.android.externalstorage.documents"

    fun register(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "openFolder" -> {
                        val path = call.argument<String>("path")?.trim().orEmpty()
                        if (path.isEmpty()) {
                            result.error("bad_args", "path required", null)
                            return@setMethodCallHandler
                        }
                        try {
                            result.success(openFolder(path))
                        } catch (e: Exception) {
                            result.error("open_failed", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun openFolder(path: String): Boolean {
        val ctx = HailimaoApplication.appContext ?: return false
        val file = File(path)
        if (!file.exists() || !file.isDirectory) return false

        val normalized = file.absolutePath.replace('\\', '/').trimEnd('/')
        val docUri = toDocumentUri(normalized)

        if (docUri != null) {
            val viewDir = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(docUri, DocumentsContract.Document.MIME_TYPE_DIR)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            if (startSafe(ctx, viewDir)) return true

            // 部分机型用 VIEW 打不开，再试 DocumentsUI 浏览意图。
            val browse = Intent(Intent.ACTION_VIEW).apply {
                data = docUri
                addCategory(Intent.CATEGORY_DEFAULT)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            if (startSafe(ctx, browse)) return true
        }

        // 兜底：带绝对路径的 resource/folder（部分文件管理器可识别）。
        val legacy = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(Uri.fromFile(file), "resource/folder")
            putExtra("org.openintents.extra.ABSOLUTE_PATH", file.absolutePath)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        return startSafe(ctx, legacy)
    }

    private fun startSafe(ctx: android.content.Context, intent: Intent): Boolean {
        return try {
            ctx.startActivity(intent)
            true
        } catch (_: ActivityNotFoundException) {
            false
        } catch (_: SecurityException) {
            false
        } catch (_: Exception) {
            false
        }
    }

    /**
     * `/storage/emulated/0/Download/X` → `primary:Download/X`
     * `/storage/<uuid>/rel` → `<uuid>:rel`
     */
    private fun toDocumentUri(normalized: String): Uri? {
        val primary = try {
            Environment.getExternalStorageDirectory().absolutePath
                .replace('\\', '/')
                .trimEnd('/')
        } catch (_: Exception) {
            "/storage/emulated/0"
        }

        if (normalized == primary || normalized.startsWith("$primary/")) {
            val rel = normalized.removePrefix(primary).trimStart('/')
            val docId = if (rel.isEmpty()) "primary:" else "primary:$rel"
            return DocumentsContract.buildDocumentUri(DOC_AUTHORITY, docId)
        }

        val match = Regex("^/storage/([^/]+)/(.*)$").matchEntire(normalized)
            ?: return null
        val volume = match.groupValues[1]
        if (volume == "emulated" || volume == "self") return null
        val rel = match.groupValues[2]
        val docId = if (rel.isEmpty()) "$volume:" else "$volume:$rel"
        return DocumentsContract.buildDocumentUri(DOC_AUTHORITY, docId)
    }
}
