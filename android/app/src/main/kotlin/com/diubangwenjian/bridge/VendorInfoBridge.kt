package com.diubangwenjian.bridge

import android.os.Build
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/// 厂商识别（doc/后台保活改进优化方案.md §4.4/§4.5）：
/// 供 Dart 侧按 HONOR/华为/小米/OPPO/vivo/三星 分发省电设置引导。
object VendorInfoBridge {

    private const val CHANNEL = "com.diubangwenjian/vendor_info"

    fun register(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "get" -> result.success(
                        mapOf(
                            "manufacturer" to (Build.MANUFACTURER ?: ""),
                            "brand" to (Build.BRAND ?: ""),
                            "model" to (Build.MODEL ?: ""),
                            "sdkInt" to Build.VERSION.SDK_INT,
                        ),
                    )
                    else -> result.notImplemented()
                }
            }
    }
}
