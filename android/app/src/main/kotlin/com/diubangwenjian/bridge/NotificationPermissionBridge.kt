package com.diubangwenjian.bridge

import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/// 安卓 13+ 用 Activity 直接申请 POST_NOTIFICATIONS（比 permission_handler 更稳）。
object NotificationPermissionBridge {

    private const val CHANNEL = "com.diubangwenjian/notification_permission"
    private const val REQ_CODE = 0x4E01 // 'N' '01'

    private var activity: Activity? = null
    private var pendingResult: MethodChannel.Result? = null

    fun install(activity: Activity, flutterEngine: FlutterEngine) {
        this.activity = activity
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isGranted" -> result.success(isGranted(activity))
                    "request" -> request(activity, result)
                    else -> result.notImplemented()
                }
            }
    }

    fun detach(activity: Activity) {
        if (this.activity === activity) {
            this.activity = null
            pendingResult?.error("detached", "activity gone", null)
            pendingResult = null
        }
    }

    private fun isGranted(activity: Activity): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            return NotificationManagerCompat.from(activity).areNotificationsEnabled()
        }
        return ContextCompat.checkSelfPermission(
            activity,
            Manifest.permission.POST_NOTIFICATIONS,
        ) == PackageManager.PERMISSION_GRANTED
    }

    private fun request(activity: Activity, result: MethodChannel.Result) {
        if (isGranted(activity)) {
            result.success(true)
            return
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            // 旧系统无运行时弹窗，引导去系统设置改通知总开关。
            result.success(NotificationManagerCompat.from(activity).areNotificationsEnabled())
            return
        }
        if (pendingResult != null) {
            result.error("busy", "notification permission request already running", null)
            return
        }
        pendingResult = result
        ActivityCompat.requestPermissions(
            activity,
            arrayOf(Manifest.permission.POST_NOTIFICATIONS),
            REQ_CODE,
        )
    }

    fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ): Boolean {
        if (requestCode != REQ_CODE) return false
        val result = pendingResult
        pendingResult = null
        val granted = grantResults.isNotEmpty() &&
            grantResults[0] == PackageManager.PERMISSION_GRANTED
        result?.success(granted)
        return true
    }
}
