package com.hailimaofiles.bridge

import com.hailimaofiles.HailimaoApplication
import com.pravera.flutter_foreground_task.FlutterForegroundTaskLifecycleListener
import com.pravera.flutter_foreground_task.FlutterForegroundTaskStarter
import io.flutter.embedding.engine.FlutterEngine

/// NAS FGS 后台 Engine 创建时注册与主 Engine 相同的 MethodChannel 桥。
class NasForegroundTaskLifecycleListener(
    private val application: HailimaoApplication,
) : FlutterForegroundTaskLifecycleListener {
    override fun onEngineCreate(flutterEngine: FlutterEngine?) {
        flutterEngine?.let(application::registerBridges)
    }

    override fun onTaskStart(starter: FlutterForegroundTaskStarter) = Unit

    override fun onTaskRepeatEvent() = Unit

    override fun onTaskDestroy() = Unit

    override fun onEngineWillDestroy() = Unit
}
