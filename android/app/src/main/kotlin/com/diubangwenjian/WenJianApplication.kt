package com.diubangwenjian

import android.app.Application
import android.content.Context
import com.diubangwenjian.bridge.BatteryOptimizationBridge
import com.diubangwenjian.bridge.MediaStoreBridge
import com.diubangwenjian.bridge.MulticastLockBridge
import com.diubangwenjian.bridge.NasForegroundTaskLifecycleListener
import com.diubangwenjian.bridge.PresenceKeepAliveBridge
import com.diubangwenjian.bridge.StorageVolumesBridge
import com.diubangwenjian.bridge.SystemStatsBridge
import com.diubangwenjian.bridge.ThumbnailBridge
import com.diubangwenjian.bridge.VendorInfoBridge
import com.pravera.flutter_foreground_task.FlutterForegroundTaskPlugin
import io.flutter.embedding.engine.FlutterEngine

/// App process entry.
///
/// - [PresenceKeepAliveService]：NAS **关** 时的待机/传输壳
/// - flutter_foreground_task：NAS **开** 时持有 HTTP+发现的后台 Engine
class WenJianApplication : Application() {

    private lateinit var nasForegroundTaskLifecycleListener: NasForegroundTaskLifecycleListener

    override fun onCreate() {
        super.onCreate()
        instance = this
        nasForegroundTaskLifecycleListener = NasForegroundTaskLifecycleListener(this)
        FlutterForegroundTaskPlugin.addTaskLifecycleListener(nasForegroundTaskLifecycleListener)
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
