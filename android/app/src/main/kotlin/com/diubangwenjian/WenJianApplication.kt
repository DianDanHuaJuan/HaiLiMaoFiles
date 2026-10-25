package com.diubangwenjian

import android.app.Application
import android.content.Context
import com.diubangwenjian.bridge.BatteryOptimizationBridge
import com.diubangwenjian.bridge.IdentityKeyStoreBridge
import com.diubangwenjian.bridge.MediaStoreBridge
import com.diubangwenjian.bridge.MulticastLockBridge
import com.diubangwenjian.bridge.NasKeepAliveBridge
import com.diubangwenjian.bridge.StorageVolumesBridge
import com.diubangwenjian.bridge.SystemStatsBridge
import com.diubangwenjian.bridge.ThumbnailBridge
import com.diubangwenjian.bridge.TransferKeepAliveBridge
import io.flutter.embedding.engine.FlutterEngine

// App process entry; backup receivers in phase 4.
// Transfer + NAS keep-alive are foreground services for background survival.
class WenJianApplication : Application() {

    override fun onCreate() {
        super.onCreate()
        instance = this
    }

    fun registerBridges(flutterEngine: FlutterEngine) {
        IdentityKeyStoreBridge.register(flutterEngine)
        MulticastLockBridge.register(flutterEngine)
        SystemStatsBridge.register(flutterEngine)
        StorageVolumesBridge.register(flutterEngine)
        TransferKeepAliveBridge.register(flutterEngine)
        NasKeepAliveBridge.register(flutterEngine)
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
