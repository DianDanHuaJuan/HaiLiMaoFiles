package com.diubangwenjian.bridge

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import android.util.Log
import com.diubangwenjian.WenJianApplication
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/// 电池优化引导：直接打开本应用系统详情页，由用户手动设置。
object BatteryOptimizationBridge {

    private const val CHANNEL = "com.diubangwenjian/battery_optimization"
    private const val TAG = "BatteryOptBridge"

    fun register(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "openAppDetailsSettings" -> {
                        try {
                            openAppDetailsSettings()
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("app_details", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun openAppDetailsSettings() {
        val appContext = WenJianApplication.appContext
            ?: throw IllegalStateException("application context unavailable")
        val intent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
            data = Uri.parse("package:${appContext.packageName}")
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        try {
            appContext.startActivity(intent)
            Log.i(TAG, "opened APPLICATION_DETAILS")
        } catch (e: ActivityNotFoundException) {
            throw IllegalStateException("无法打开系统应用详情页", e)
        } catch (e: SecurityException) {
            throw IllegalStateException("无法打开系统应用详情页", e)
        }
    }
}
