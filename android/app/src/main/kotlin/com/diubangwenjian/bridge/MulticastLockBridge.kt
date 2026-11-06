package com.diubangwenjian.bridge

import android.content.Context
import android.net.wifi.WifiManager
import com.diubangwenjian.WenJianApplication
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// WifiManager.MulticastLock bridge for UDP announce discovery.
// 持锁期间组播包不被 ROM 电源管理丢弃（doc/03 阶段 2 风险预案）。
object MulticastLockBridge {

    private const val CHANNEL = "com.diubangwenjian/multicast_lock"

    private var lock: WifiManager.MulticastLock? = null

    fun register(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "acquire" -> acquire(result)
                    "release" -> release(result)
                    else -> result.notImplemented()
                }
            }
    }

    private fun acquire(result: MethodChannel.Result) {
        try {
            // 断网后旧 lock 可能名存实亡：若已 held 先放下再新建（与冷启配套）。
            if (lock?.isHeld == true) {
                try {
                    lock?.release()
                } catch (_: Exception) {
                }
                lock = null
            }
            val appContext = WenJianApplication.appContext
                ?: run {
                    result.error("no_context", "application context unavailable", null)
                    return
                }
            val wifi = appContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
            lock = wifi.createMulticastLock("diubangwenjian_discovery").apply {
                setReferenceCounted(false)
                acquire()
            }
            result.success(true)
        } catch (e: Exception) {
            result.error("acquire_failed", e.message, null)
        }
    }

    private fun release(result: MethodChannel.Result) {
        try {
            lock?.takeIf { it.isHeld }?.release()
            lock = null
            result.success(true)
        } catch (e: Exception) {
            lock = null
            result.error("release_failed", e.message, null)
        }
    }
}
