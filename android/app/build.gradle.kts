import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

android {
    namespace = "com.hailimaofiles"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        // 正式 applicationId：见 docs/品牌与包名字典.md
        applicationId = "com.hailimaofiles"
        // 兼容性基线：Android 7 / API 24（doc/03_施工规划.md §四）
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (keystorePropertiesFile.exists()) {
            create("release") {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = keystoreProperties["storeFile"]?.let { file(it) }
                storePassword = keystoreProperties["storePassword"] as String
            }
        }
    }

    buildTypes {
        release {
            // 有 android/key.properties → 正式签名；否则 debug（仅本机试构建）
            // ⚠️ key.properties / .jks 勿提交 git。见 docs/品牌与包名字典.md
            signingConfig = if (keystorePropertiesFile.exists()) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }

    // release/bundle 丢弃 x86/_64（商店包减体积）；debug 保留给 TV/手机模拟器。
    // Flutter 会改 abiFilters，故用 packaging excludes，且仅在正式构建任务时生效。
    packaging {
        jniLibs {
            val stripEmulatorAbis = gradle.startParameter.taskNames.any { name ->
                name.contains("Release", ignoreCase = true) ||
                    name.contains("Bundle", ignoreCase = true)
            }
            if (stripEmulatorAbis) {
                excludes += listOf("**/x86_64/**", "**/x86/**")
            }
        }
    }
}

configurations.all {
    resolutionStrategy {
        // photo_manager pulls Glide 5.0.0 which has split artifacts not yet
        // published to Maven Central. Force 4.x until the ecosystem catches up.
        force("com.github.bumptech.glide:glide:4.16.0")
    }
}

dependencies {
    implementation("androidx.core:core-ktx:1.13.1")
}

flutter {
    source = "../.."
}
