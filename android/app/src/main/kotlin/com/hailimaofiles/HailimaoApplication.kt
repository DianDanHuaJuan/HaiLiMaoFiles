package com.hailimaofiles

import android.app.Application
import android.content.Context
import com.hailimaofiles.bridge.BatteryOptimizationBridge
import com.hailimaofiles.bridge.MediaStoreBridge
import com.hailimaofiles.bridge.MulticastLockBridge
import com.hailimaofiles.bridge.NasForegroundTaskLifecycleListener
import com.hailimaofiles.bridge.OpenFolderBridge
import com.hailimaofiles.bridge.PresenceKeepAliveBridge
import com.hailimaofiles.bridge.StorageVolumesBridge
import com.hailimaofiles.bridge.SystemStatsBridge
import com.hailimaofiles.bridge.ThumbnailBridge
import com.hailimaofiles.bridge.VendorInfoBridge
import com.pravera.flutter_foreground_task.FlutterForegroundTaskPlugin
import io.flutter.embedding.engine.FlutterEngine

/// App process entry.
///
/// - [PresenceKeepAliveService]：NAS **关** 时的待机/传输壳
/// - flutter_foreground_task：NAS **开** 时持有 HTTP+发现的后台 Engine
class HailimaoApplication : Application() {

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
        OpenFolderBridge.register(flutterEngine)
        PresenceKeepAliveBridge.register(flutterEngine)
        VendorInfoBridge.register(flutterEngine)
        ThumbnailBridge.register(flutterEngine)
        MediaStoreBridge.register(flutterEngine)
        BatteryOptimizationBridge.register(flutterEngine)
    }

    companion object {
        @Volatile
        private var instance: HailimaoApplication? = null

        /** Application context for platform bridges (MulticastLock etc.). */
        val appContext: Context?
            get() = instance?.applicationContext
    }
}
