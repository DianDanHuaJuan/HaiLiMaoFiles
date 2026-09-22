package com.diubangwenjian

import android.app.Application
import android.content.Context
import com.diubangwenjian.bridge.IdentityKeyStoreBridge
import com.diubangwenjian.bridge.MulticastLockBridge
import com.diubangwenjian.bridge.SystemStatsBridge
import io.flutter.embedding.engine.FlutterEngine

// App process entry; foreground-task lifecycle listener is
// attached in phase 3 (NAS switch), backup receivers in phase 4.
class WenJianApplication : Application() {

    override fun onCreate() {
        super.onCreate()
        instance = this
    }

    fun registerBridges(flutterEngine: FlutterEngine) {
        IdentityKeyStoreBridge.register(flutterEngine)
        MulticastLockBridge.register(flutterEngine)
        SystemStatsBridge.register(flutterEngine)
    }

    companion object {
        @Volatile
        private var instance: WenJianApplication? = null

        /** Application context for platform bridges (MulticastLock etc.). */
        val appContext: Context?
            get() = instance?.applicationContext
    }
}
