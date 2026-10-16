package com.diubangwenjian

import com.diubangwenjian.bridge.KeyboardInsetBridge
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        (application as? WenJianApplication)?.registerBridges(flutterEngine)
        KeyboardInsetBridge.install(this, flutterEngine)
    }
}
