package com.diubangwenjian.bridge

import android.app.Activity
import android.os.Build
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsAnimationCompat
import androidx.core.view.WindowInsetsCompat
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// 键盘动画开始时，系统已经给出最终 ime 高度。只把这个终点交给 Flutter，
// 不替换 FlutterView 上引擎自己的 inset 回调。
object KeyboardInsetBridge {

    private const val CHANNEL = "com.diubangwenjian/keyboard_inset"

    fun install(activity: Activity, flutterEngine: FlutterEngine) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        val decor = activity.window.decorView
        ViewCompat.setWindowInsetsAnimationCallback(
            decor,
            object : WindowInsetsAnimationCompat.Callback(
                DISPATCH_MODE_CONTINUE_ON_SUBTREE,
            ) {
                override fun onProgress(
                    insets: WindowInsetsCompat,
                    runningAnimations: MutableList<WindowInsetsAnimationCompat>,
                ): WindowInsetsCompat = insets

                override fun onStart(
                    animation: WindowInsetsAnimationCompat,
                    bounds: WindowInsetsAnimationCompat.BoundsCompat,
                ): WindowInsetsAnimationCompat.BoundsCompat {
                    if (animation.typeMask and WindowInsetsCompat.Type.ime() == 0) {
                        return bounds
                    }
                    val root = ViewCompat.getRootWindowInsets(decor)
                    val showing = root?.isVisible(WindowInsetsCompat.Type.ime()) == true
                    if (!showing) return bounds
                    val fromRoot = root.getInsets(WindowInsetsCompat.Type.ime()).bottom
                    val imePx = if (fromRoot > 0) fromRoot else bounds.upperBound.bottom
                    if (imePx <= 0) return bounds
                    val logical = imePx / decor.resources.displayMetrics.density
                    channel.invokeMethod("target", logical.toDouble())
                    return bounds
                }
            },
        )
    }
}
