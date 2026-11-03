package com.diubangwenjian

import android.app.Application
import android.content.Context
import com.diubangwenjian.bridge.BatteryOptimizationBridge
import com.diubangwenjian.bridge.MediaStoreBridge
import com.diubangwenjian.bridge.MulticastLockBridge
import com.diubangwenjian.bridge.PresenceKeepAliveBridge
import com.diubangwenjian.bridge.StorageVolumesBridge
import com.diubangwenjian.bridge.SystemStatsBridge
import com.diubangwenjian.bridge.ThumbnailBridge
import com.diubangwenjian.bridge.VendorInfoBridge
import io.flutter.embedding.engine.FlutterEngine

// App process entry; backup receivers in phase 4.
// Unified presence keep-alive is the foreground service for background survival
// (doc/后台保活改进优化方案.md §4.1：standby/transfer/nas 合一).
class WenJianApplication : Application() {

    override fun onCreate() {
        super.onCreate()
        instance = this
    }

    fun registerBridges(flutterEngine: FlutterEngine) {
        MulticastLockBridge.register(flutterEngine)
        SystemStatsBridge.register(flutterEngine)
        StorageVolumesBridge.register(flutterEngine)
        PresenceKeepAliveBridge.register(flutterEngine)
        VendorInfoBridge.register(flutterEngine)
        ThumbnailBridge.register(flutterEngine)
        MediaStoreBridge.register(flutterEngine)
        BatteryOptimizationBridge.register(flutterEngine)
    }

    companion object {
        @Volatile
        private var instance: WenJianApplication? = null

        /** Application context for platform bridges (MulticastLock etc.). */
        val appContext: Context?
            get() = instance?.applicationContext
    }
}
