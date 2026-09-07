package com.diubangwenjian.bridge

import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// WifiManager.MulticastLock bridge for UDP announce discovery.
// Phase 0 stub: channel is registered but not implemented yet;
// real lock acquire/release lands in phase 2 (doc/03 阶段2).
object MulticastLockBridge {

    private const val CHANNEL = "com.diubangwenjian/multicast_lock"

    fun register(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    else -> result.notImplemented()
                }
            }
    }
}
