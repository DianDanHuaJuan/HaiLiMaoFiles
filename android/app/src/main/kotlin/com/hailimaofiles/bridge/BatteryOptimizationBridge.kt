package com.hailimaofiles.bridge

import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import com.hailimaofiles.HailimaoApplication
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/// 保活引导跳转：本应用详情（电池优化等）/ 自启动设置。
///
/// 小米 MIUI（尤其 Android 7）：标准 [Settings.ACTION_APPLICATION_DETAILS_SETTINGS]
/// 会落到 Settings 的 InstalledAppDetails，与「设置 → 应用管理 → 本应用」不同；
/// 详情页优先 `miui.intent.action.APP_MANAGER_APPLICATION_DETAIL`。
///
/// 自启动：无 Android 统一 Intent。ColorOS「设置 → 应用」是
/// [AppSettingsActivity]（`com.android.settings.action.APP_LIST`），
/// 与「应用管理」([Settings.ACTION_APPLICATION_SETTINGS]) 不是同一页；
/// 新系统常因 `OPLUS_COMPONENT_SAFE` / 未导出拦截自启动与「应用」页，
/// 此时回退到设置首页，由文案引导「应用 → 自启动」。
object BatteryOptimizationBridge {

    private const val CHANNEL = "com.hailimaofiles/battery_optimization"
    private const val MIUI_APP_DETAIL_ACTION =
        "miui.intent.action.APP_MANAGER_APPLICATION_DETAIL"
    private const val OPLUS_APP_LIST_ACTION = "com.android.settings.action.APP_LIST"

    fun register(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "openAppDetailsSettings" -> {
                        try {
                            openAppDetailsSettings()
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("app_details", e.message, null)
                        }
                    }
                    "openAutoStartSettings" -> {
                        try {
                            openAutoStartSettings()
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("auto_start", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun openAppDetailsSettings() {
        val appContext = HailimaoApplication.appContext
            ?: throw IllegalStateException("application context unavailable")
        launchFirst(appDetailsIntents(appContext.packageName), "无法打开系统应用详情页")
    }

    private fun openAutoStartSettings() {
        val appContext = HailimaoApplication.appContext
            ?: throw IllegalStateException("application context unavailable")
        val packageName = appContext.packageName
        val oplusFamily = isOplusFamily()
        val candidates = buildList {
            addAll(manufacturerAutoStartIntents(packageName))
            if (oplusFamily) {
                // ColorOS：设置 → 应用（≠ 应用管理）→ 自启动
                addAll(oplusAppsPageIntents())
                // 私有页被拦时落到设置首页，勿用 APPLICATION_SETTINGS（那是应用管理）。
                add(Intent(Settings.ACTION_SETTINGS))
            } else {
                addAll(appDetailsIntents(packageName))
            }
        }
        launchFirst(candidates, "无法打开自启动设置页")
    }

    private fun isOplusFamily(): Boolean {
        val manufacturer = Build.MANUFACTURER.lowercase()
        val brand = Build.BRAND.lowercase()
        return manufacturer.contains("oppo") || manufacturer.contains("realme") ||
            manufacturer.contains("oneplus") || brand.contains("oppo") ||
            brand.contains("realme") || brand.contains("oneplus")
    }

    /// ColorOS「设置 → 应用」页（AppSettingsActivity），不是「应用管理」。
    private fun oplusAppsPageIntents(): List<Intent> {
        return listOf(
            Intent(OPLUS_APP_LIST_ACTION).apply {
                addCategory(Intent.CATEGORY_DEFAULT)
            },
            Intent(OPLUS_APP_LIST_ACTION).apply {
                addCategory(Intent.CATEGORY_DEFAULT)
                component = ComponentName(
                    "com.android.settings",
                    "com.oplus.settings.OplusSettingsActivity\$AppSettingsActivity",
                )
            },
        )
    }

    private fun appDetailsIntents(packageName: String): List<Intent> {
        return listOf(
            Intent(MIUI_APP_DETAIL_ACTION).apply {
                addCategory(Intent.CATEGORY_DEFAULT)
                putExtra("package_name", packageName)
                putExtra("extra_pkgname", packageName)
            },
            Intent().apply {
                setClassName(
                    "com.miui.securitycenter",
                    "com.miui.appmanager.ApplicationsDetailsActivity",
                )
                putExtra("package_name", packageName)
                putExtra("extra_pkgname", packageName)
            },
            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                data = Uri.parse("package:$packageName")
            },
        )
    }

    private fun manufacturerAutoStartIntents(packageName: String): List<Intent> {
        val manufacturer = Build.MANUFACTURER.lowercase()
        val brand = Build.BRAND.lowercase()
        val intents = mutableListOf<Intent>()

        fun component(pkg: String, cls: String, extras: Map<String, String> = emptyMap()): Intent {
            return Intent().apply {
                component = ComponentName(pkg, cls)
                extras.forEach { (k, v) -> putExtra(k, v) }
            }
        }

        fun action(action: String, extras: Map<String, String> = emptyMap()): Intent {
            return Intent(action).apply {
                extras.forEach { (k, v) -> putExtra(k, v) }
            }
        }

        when {
            manufacturer.contains("xiaomi") || brand.contains("xiaomi") ||
                brand.contains("redmi") || brand.contains("poco") -> {
                intents += component(
                    "com.miui.securitycenter",
                    "com.miui.permcenter.autostart.AutoStartManagementActivity",
                )
            }

            isOplusFamily() -> {
                // 新 ColorOS 常因 OPLUS_COMPONENT_SAFE 拒绝；仍先试。
                intents += action(
                    "com.oplus.battery.permission.startup.StartupAppListActivity",
                )
                intents += component(
                    "com.oplus.battery",
                    "com.oplus.startupapp.view.StartupAppListActivity",
                )
                intents += component(
                    "com.coloros.safecenter",
                    "com.coloros.safecenter.permission.startup.StartupAppListActivity",
                )
                intents += component(
                    "com.coloros.safecenter",
                    "com.coloros.safecenter.startupapp.StartupAppListActivity",
                )
                intents += component(
                    "com.oppo.safe",
                    "com.oppo.safe.permission.startup.StartupAppListActivity",
                )
                if (manufacturer.contains("oneplus") || brand.contains("oneplus")) {
                    intents += component(
                        "com.oneplus.security",
                        "com.oneplus.security.chainlaunch.view.ChainLaunchAppListActivity",
                        mapOf(
                            "packageName" to packageName,
                            "package_name" to packageName,
                        ),
                    )
                }
                if (manufacturer.contains("realme") || brand.contains("realme")) {
                    intents += component(
                        "com.realme.securitycenter",
                        "com.realme.securitycenter.startup.manager.StartupAppListActivity",
                        mapOf(
                            "packageName" to packageName,
                            "package_name" to packageName,
                        ),
                    )
                }
            }

            manufacturer.contains("vivo") || brand.contains("vivo") ||
                brand.contains("iqoo") || manufacturer.contains("iqoo") -> {
                intents += component(
                    "com.iqoo.secure",
                    "com.iqoo.secure.ui.phoneoptimize.AddWhiteListActivity",
                    mapOf("packageName" to packageName),
                )
                intents += component(
                    "com.vivo.permissionmanager",
                    "com.vivo.permissionmanager.activity.BgStartUpManagerActivity",
                )
            }

            manufacturer.contains("huawei") || brand.contains("huawei") ||
                manufacturer.contains("honor") || brand.contains("honor") -> {
                intents += component(
                    "com.huawei.systemmanager",
                    "com.huawei.systemmanager.startupmgr.ui.StartupNormalAppListActivity",
                )
                intents += component(
                    "com.huawei.systemmanager",
                    "com.huawei.systemmanager.optimize.process.ProtectActivity",
                )
                intents += component(
                    "com.hihonor.systemmanager",
                    "com.huawei.systemmanager.startupmgr.ui.StartupNormalAppListActivity",
                )
            }
        }
        return intents
    }

    private fun launchFirst(candidates: List<Intent>, errorMessage: String) {
        val appContext = HailimaoApplication.appContext
            ?: throw IllegalStateException("application context unavailable")
        val pm = appContext.packageManager
        var lastError: Exception? = null
        for (intent in candidates) {
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            // 不因 resolveActivity==null 跳过显式组件：部分 ROM resolve 为 null 仍可启动。
            val hasExplicit = intent.component != null
            if (!hasExplicit && intent.resolveActivity(pm) == null) continue
            try {
                appContext.startActivity(intent)
                return
            } catch (e: ActivityNotFoundException) {
                lastError = e
            } catch (e: SecurityException) {
                lastError = e
            }
        }
        throw IllegalStateException(errorMessage, lastError)
    }
}
