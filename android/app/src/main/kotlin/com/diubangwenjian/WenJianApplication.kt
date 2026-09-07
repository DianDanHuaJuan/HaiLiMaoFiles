package com.diubangwenjian

import com.diubangwenjian.bridge.IdentityKeyStoreBridge
import com.diubangwenjian.bridge.MulticastLockBridge
import io.flutter.app.FlutterApplication
import io.flutter.embedding.engine.FlutterEngine

// App process entry; foreground-task lifecycle listener is
// attached in phase 3 (NAS switch), backup receivers in phase 4.
class WenJianApplication : FlutterApplication() {

    fun registerBridges(flutterEngine: FlutterEngine) {
        IdentityKeyStoreBridge.register(flutterEngine)
        MulticastLockBridge.register(flutterEngine)
    }
}
