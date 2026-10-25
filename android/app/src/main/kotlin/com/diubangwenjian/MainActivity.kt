package com.diubangwenjian

import com.diubangwenjian.bridge.KeyboardInsetBridge
import com.diubangwenjian.bridge.NotificationPermissionBridge
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        (application as? WenJianApplication)?.registerBridges(flutterEngine)
        KeyboardInsetBridge.install(this, flutterEngine)
        NotificationPermissionBridge.install(this, flutterEngine)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<String>,
        grantResults: IntArray,
    ) {
        if (NotificationPermissionBridge.onRequestPermissionsResult(
                requestCode,
                permissions,
                grantResults,
            )
        ) {
            return
        }
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    override fun onDestroy() {
        NotificationPermissionBridge.detach(this)
        super.onDestroy()
    }
}
