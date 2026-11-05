package com.diubangwenjian.bridge

import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import com.diubangwenjian.MainActivity
import com.diubangwenjian.R
import com.diubangwenjian.WenJianApplication
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/// 统一前台保活（doc/后台保活改进优化方案.md §4.1/§4.2）。
///
/// 三态标记（standby/transfer/nas）合成单条 specialUse 常驻通知，
/// 优先级 transfer > nas > standby；服务内持有 WifiLock（高 perf）
/// 与 PartialWakeLock，尽力保住熄屏后的 WLAN 与 isolate 心跳调度。
/// 用户点通知「停止保活」只挂起 standby；传输/NAS 仍受保护。
object PresenceKeepAliveBridge {

    private const val CHANNEL = "com.diubangwenjian/presence_keepalive"

    fun register(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                val ctx = WenJianApplication.appContext
                if (ctx == null) {
                    result.error("no_context", "app not ready", null)
                    return@setMethodCallHandler
                }
                when (call.method) {
                    "setStandby" -> {
                        PresenceKeepAliveService.standbyOn =
                            call.argument<Boolean>("enabled") ?: false
                        PresenceKeepAliveService.sync(ctx)
                        result.success(null)
                    }
                    "setTransfer" -> {
                        PresenceKeepAliveService.transferOn =
                            call.argument<Boolean>("enabled") ?: false
                        if (PresenceKeepAliveService.transferOn) {
                            PresenceKeepAliveService.transferTitle =
                                call.argument<String>("title") ?: "文件传输中"
                            PresenceKeepAliveService.transferText =
                                call.argument<String>("text") ?: "正在接收文件"
                        }
                        PresenceKeepAliveService.sync(ctx)
                        result.success(null)
                    }
                    "setNas" -> {
                        PresenceKeepAliveService.nasOn =
                            call.argument<Boolean>("enabled") ?: false
                        PresenceKeepAliveService.sync(ctx)
                        result.success(null)
                    }
                    "state" -> result.success(PresenceKeepAliveService.stateMap())
                    "reEnable" -> {
                        PresenceKeepAliveService.setUserDisabled(false)
                        PresenceKeepAliveService.sync(ctx)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }
}

/// 唯一保活前台服务：合并原 Transfer/Nas 两个服务（方案 §4.1）。
class PresenceKeepAliveService : Service() {

    private var wifiLock: WifiManager.WifiLock? = null
    private var wakeLock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        acquireLocks()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            // 通知栏「停止保活」：记住选择，仅挂起 standby（传输/NAS 不受影响）
            setUserDisabled(true)
            standbyOn = false
            ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
            stopSelf()
            return START_NOT_STICKY
        }
        // START_STICKY 进程被杀后的裸拉起（intent == null）：恢复待机在线
        if (intent == null && !userDisabled) {
            standbyOn = true
        }
        goForeground()
        return START_STICKY
    }

    /// 划掉任务 = 用户终止：停服且不走 sticky 复活（docs/后台保活策略.md）。
    override fun onTaskRemoved(rootIntent: Intent?) {
        setUserDisabled(true)
        standbyOn = false
        transferOn = false
        nasOn = false
        try {
            ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        } catch (_: Exception) {
        }
        stopSelf()
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        releaseLocks()
        super.onDestroy()
    }

    /// 进入前台（API 34+ 声明 specialUse 类型）。
    private fun goForeground() {
        val notification = buildNotification()
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE,
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun currentTitle(): String = when {
        transferOn -> transferTitle
        nasOn -> "NAS 服务运行中"
        else -> "在线 · 可接收文件"
    }

    private fun currentText(): String = when {
        transferOn -> transferText
        nasOn -> "局域网文件共享已开启"
        else -> "熄屏期间已配对设备仍可向你发送文件"
    }

    private fun buildNotification(): Notification {
        ensureChannel()
        val launch = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val stop = PendingIntent.getService(
            this,
            1,
            Intent(this, PresenceKeepAliveService::class.java).setAction(ACTION_STOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle(currentTitle())
            .setContentText(currentText())
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentIntent(launch)
            .addAction(
                android.R.drawable.ic_menu_close_clear_cancel,
                "停止保活",
                stop,
            )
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
            "后台在线",
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = "熄屏期间保持在线，可接收已配对设备发送的文件"
            setShowBadge(false)
        }
        mgr.createNotificationChannel(channel)
    }

    /// WifiLock + PartialWakeLock（方案 §4.2）：尽力而为层，成对申请释放。
    @SuppressLint("WakelockTimeout")
    private fun acquireLocks() {
        try {
            val wifi =
                applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
            @Suppress("DEPRECATION")
            wifiLock = wifi
                ?.createWifiLock(
                    WifiManager.WIFI_MODE_FULL_HIGH_PERF,
                    "diubangwenjian_presence",
                )?.apply {
                    setReferenceCounted(false)
                    acquire()
                }
            val pm =
                applicationContext.getSystemService(Context.POWER_SERVICE) as? PowerManager
            wakeLock = pm
                ?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "diubangwenjian:presence")
                ?.apply {
                    setReferenceCounted(false)
                    acquire()
                }
        } catch (e: Exception) {
            Log.w(TAG, "acquire locks failed: ${e.message}")
        }
    }

    private fun releaseLocks() {
        try {
            wifiLock?.takeIf { it.isHeld }?.release()
        } catch (_: Exception) {}
        try {
            wakeLock?.takeIf { it.isHeld }?.release()
        } catch (_: Exception) {}
        wifiLock = null
        wakeLock = null
    }

    companion object {
        private const val TAG = "PresenceKeepAlive"
        private const val CHANNEL_ID = "presence_keepalive"
        private const val NOTIFICATION_ID = 52443
        private const val PREFS = "presence_keepalive"
        private const val KEY_USER_DISABLED = "user_disabled"
        const val ACTION_STOP = "com.diubangwenjian.presence.STOP"

        /// 三态标记（进程级静态；进程死后由 START_STICKY 裸拉起恢复 standby）
        @Volatile
        var standbyOn = false

        @Volatile
        var transferOn = false

        @Volatile
        var nasOn = false

        @Volatile
        var transferTitle = "文件传输中"

        @Volatile
        var transferText = "正在接收文件"

        val userDisabled: Boolean
            get() = prefs()?.getBoolean(KEY_USER_DISABLED, false) ?: false

        fun setUserDisabled(disabled: Boolean) {
            prefs()?.edit()?.putBoolean(KEY_USER_DISABLED, disabled)?.apply()
        }

        private fun prefs(): SharedPreferences? =
            WenJianApplication.appContext
                ?.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

        fun stateMap(): Map<String, Boolean> = mapOf(
            "standby" to standbyOn,
            "transfer" to transferOn,
            "nas" to nasOn,
            "userDisabled" to userDisabled,
        )

        /// 按标记重算服务生命周期：任一有效标记 → 起服务；全空 → 停服务。
        /// standby 受用户「停止保活」选择约束；transfer/nas 不受其约束。
        fun sync(context: Context) {
            val active = transferOn || nasOn || (standbyOn && !userDisabled)
            if (!active) {
                context.stopService(
                    Intent(context, PresenceKeepAliveService::class.java),
                )
                return
            }
            val intent = Intent(context, PresenceKeepAliveService::class.java)
            try {
                if (Build.VERSION.SDK_INT >= 26) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
            } catch (e: Exception) {
                // Android 12+ 后台启动 FGS 受限：待机服务已在运行时无碍
                Log.w(TAG, "sync start failed: ${e.message}")
            }
        }
    }
}
