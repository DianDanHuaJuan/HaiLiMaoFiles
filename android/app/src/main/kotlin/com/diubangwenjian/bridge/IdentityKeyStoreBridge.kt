package com.diubangwenjian.bridge

import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// Native Android keystore bridge for the TLS identity private key.
// Phase 0 stub: channel is registered but not implemented yet;
// real storage lands in phase 1 (doc/03 阶段1: identity_key_store).
object IdentityKeyStoreBridge {

    private const val CHANNEL = "com.diubangwenjian/identity_key_store"

    fun register(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    else -> result.notImplemented()
                }
            }
    }
}
