plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.diubangwenjian"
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
        applicationId = "com.diubangwenjian"
        // 兼容性基线：Android 7 / API 24（doc/03_施工规划.md §四）
        // 显式固定，不随 Flutter 默认值抬升
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
        }
    }

    // 丢弃 x86_64（模拟器/极少设备）。Flutter 插件会 clear 并写回三 ABI 的
    // buildTypes.ndk.abiFilters，defaultConfig 里设无效；用 packaging 从最终 APK 剔除。
    packaging {
        jniLibs {
            excludes += listOf("**/x86_64/**", "**/x86/**")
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

