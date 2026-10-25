package com.diubangwenjian.bridge

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import com.diubangwenjian.MainActivity
import com.diubangwenjian.R
import com.diubangwenjian.WenJianApplication
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/// NAS 开启期间常驻 specialUse 前台服务，降低熄屏/后台被杀概率。
object NasKeepAliveBridge {

    private const val CHANNEL = "com.diubangwenjian/nas_keepalive"

    fun register(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                val ctx = WenJianApplication.appContext
                if (ctx == null) {
                    result.error("no_context", "app not ready", null)
                    return@setMethodCallHandler
                }
                when (call.method) {
                    "start" -> {
                        val title = call.argument<String>("title") ?: "NAS 服务运行中"
                        val text = call.argument<String>("text") ?: "局域网文件共享已开启"
                        NasKeepAliveService.start(ctx, title, text)
                        result.success(null)
                    }
                    "stop" -> {
                        NasKeepAliveService.stop(ctx)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }
}

class NasKeepAliveService : Service() {

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val title = intent?.getStringExtra(EXTRA_TITLE) ?: "NAS 服务运行中"
        val text = intent?.getStringExtra(EXTRA_TEXT) ?: "局域网文件共享已开启"
        val notification = buildNotification(title, text)
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE,
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
        return START_STICKY
    }

    private fun buildNotification(title: String, text: String): Notification {
        ensureChannel()
        val launch = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle(title)
            .setContentText(text)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentIntent(launch)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .build()
    }

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT < 26) return
        val mgr = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        val channel = NotificationChannel(
            CHANNEL_ID,
            "NAS 服务",
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = "NAS 开启时保持后台运行"
            setShowBadge(false)
        }
        mgr.createNotificationChannel(channel)
    }

    companion object {
        private const val CHANNEL_ID = "nas_keepalive"
        private const val NOTIFICATION_ID = 52442
        private const val EXTRA_TITLE = "title"
        private const val EXTRA_TEXT = "text"

        fun start(context: Context, title: String, text: String) {
            val intent = Intent(context, NasKeepAliveService::class.java)
                .putExtra(EXTRA_TITLE, title)
                .putExtra(EXTRA_TEXT, text)
            if (Build.VERSION.SDK_INT >= 26) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, NasKeepAliveService::class.java))
        }
    }
}
