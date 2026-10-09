package com.diubangwenjian.bridge

import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.BatteryManager
import android.os.Environment
import android.os.StatFs
import com.diubangwenjian.WenJianApplication
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/// 本机内存 / 存储 / 电量采集（概览 + peer.status）。
object SystemStatsBridge {

    private const val CHANNEL = "com.diubangwenjian/system_stats"

    fun register(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getStats" -> result.success(readStats())
                    "getFreeBytes" -> {
                        val path = call.argument<String>("path")
                        if (path.isNullOrBlank()) {
                            result.error("bad_args", "path required", null)
                            return@setMethodCallHandler
                        }
                        result.success(freeBytes(path))
                    }
                    "getPathStats" -> {
                        val path = call.argument<String>("path")
                        if (path.isNullOrBlank()) {
                            result.error("bad_args", "path required", null)
                            return@setMethodCallHandler
                        }
                        result.success(pathStats(path))
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun freeBytes(path: String): Long {
        return try {
            val stat = StatFs(path)
            stat.availableBlocksLong * stat.blockSizeLong
        } catch (_: Exception) {
            -1L
        }
    }

    /** 任意已挂载路径的总容量 / 可用（OTG、SD 等）。失败返回 0。 */
    private fun pathStats(path: String): Map<String, Long> {
        return try {
            val stat = StatFs(path)
            val block = stat.blockSizeLong
            mapOf(
                "total" to stat.blockCountLong * block,
                "avail" to stat.availableBlocksLong * block,
            )
        } catch (_: Exception) {
            mapOf("total" to 0L, "avail" to 0L)
        }
    }

    private fun readStats(): Map<String, Any> {
        val ctx = WenJianApplication.appContext
            ?: return emptyMap()

        var memTotal = 0L
        var memAvail = 0L
        try {
            val am = ctx.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
            val info = ActivityManager.MemoryInfo()
            am.getMemoryInfo(info)
            memTotal = info.totalMem
            memAvail = info.availMem
        } catch (_: Exception) {
        }

        var storageTotal = 0L
        var storageAvail = 0L
        try {
            val path = Environment.getDataDirectory()
            val stat = StatFs(path.path)
            storageTotal = stat.blockCountLong * stat.blockSizeLong
            storageAvail = stat.availableBlocksLong * stat.blockSizeLong
        } catch (_: Exception) {
        }

        val battery = readBattery(ctx)

        return mapOf(
            "memTotal" to memTotal,
            "memAvail" to memAvail,
            "storageTotal" to storageTotal,
            "storageAvail" to storageAvail,
            "batteryPercent" to battery.first,
            "isCharging" to battery.second,
        )
    }

    private fun readBattery(ctx: Context): Pair<Int, Boolean> {
        return try {
            val batteryManager =
                ctx.getSystemService(Context.BATTERY_SERVICE) as BatteryManager
            var percent =
                batteryManager.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY)
            if (percent < 0 || percent > 100) {
                percent = 0
            }
            val batteryIntent =
                ctx.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
            val status = batteryIntent?.getIntExtra(
                BatteryManager.EXTRA_STATUS,
                BatteryManager.BATTERY_STATUS_UNKNOWN,
            ) ?: BatteryManager.BATTERY_STATUS_UNKNOWN
            val isCharging =
                status == BatteryManager.BATTERY_STATUS_CHARGING ||
                    status == BatteryManager.BATTERY_STATUS_FULL
            Pair(percent, isCharging)
        } catch (_: Exception) {
            Pair(0, false)
        }
    }
}
