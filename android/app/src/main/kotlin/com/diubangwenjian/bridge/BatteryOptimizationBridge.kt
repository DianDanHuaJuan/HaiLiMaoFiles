package com.diubangwenjian.bridge

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.PowerManager
import android.provider.Settings
import com.diubangwenjian.WenJianApplication
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/// 电池优化引导（doc/后台保活改进优化方案.md §4.3）：
/// isIgnoring 检测豁免状态 / requestIgnore 系统一键豁免弹窗（ROM
/// 屏蔽时回退应用详情页）/ openBatterySaverSettings 直达电池设置。
object BatteryOptimizationBridge {

    private const val CHANNEL = "com.diubangwenjian/battery_optimization"

    fun register(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                val appContext = WenJianApplication.appContext
                if (appContext == null) {
                    result.error("no_context", "app not ready", null)
                    return@setMethodCallHandler
                }
                when (call.method) {
                    "isIgnoring" -> {
                        val pm =
                            appContext.getSystemService(Context.POWER_SERVICE)
                                    as? PowerManager
                        val ignoring = pm
                            ?.isIgnoringBatteryOptimizations(appContext.packageName)
                            ?: false
                        result.success(ignoring)
                    }
                    "requestIgnore" -> {
                        try {
                            val intent =
                                Intent(
                                    Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                                    Uri.parse("package:${appContext.packageName}"),
                                ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            appContext.startActivity(intent)
                            result.success(true)
                        } catch (e: Exception) {
                            // 部分 ROM 屏蔽该系统弹窗：回退应用详情页
                            try {
                                openAppDetailsSettings()
                                result.success(false)
                            } catch (e2: Exception) {
                                result.error("request_ignore", e2.message, null)
                            }
                        }
                    }
                    "openBatterySaverSettings" -> {
                        try {
                            openBatterySaverSettings()
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("battery_settings", e.message, null)
                        }
                    }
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
        } catch (e: ActivityNotFoundException) {
            throw IllegalStateException("无法打开系统应用详情页", e)
        } catch (e: SecurityException) {
            throw IllegalStateException("无法打开系统应用详情页", e)
        }
    }

    /// 电池相关设置页：厂商各异，逐个尝试后回退设置首页（§4.4(a)）。
    private fun openBatterySaverSettings() {
        val appContext = WenJianApplication.appContext
            ?: throw IllegalStateException("application context unavailable")
        val actions = listOf(
            "android.settings.IGNORE_BATTERY_OPTIMIZATION_SETTINGS",
            "android.settings.BATTERY_SAVER_SETTINGS",
        )
        var lastError: Exception? = null
        for (action in actions) {
            try {
                appContext.startActivity(
                    Intent(action).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                )
                return
            } catch (e: Exception) {
                lastError = e
            }
        }
        try {
            appContext.startActivity(
                Intent(Settings.ACTION_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            )
        } catch (e: Exception) {
            throw IllegalStateException("无法打开系统设置", lastError ?: e)
        }
    }
}
