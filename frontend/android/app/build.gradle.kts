import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

/**
 * 发布签名（见 `doc/release-guide.md` §1）。
 *
 * `android/key.properties` **不入库**（里面是 keystore 的明文密码），
 * 用 `build/_make-keystore.mjs` 生成，或照文档里的 `keytool` 命令自己来。
 *
 * 两种签名的区别不是「规范问题」，是三个具体后果：
 *   · debug 签名的包**上不了架**；
 *   · debug key 是**跟机器走**的 —— 换台电脑构建出的包签名不同，
 *     装过旧包的手机必须**先卸载**才能装新的（数据一起没）；
 *   · 真 release 签名一旦用于上架，就**必须永久保管**：换了签名商店拒收更新，
 *     丢了它那个应用就再也更新不了了。
 *
 * 所以这里的行为是：**有 key.properties 就用它；没有就回退 debug 签名，
 * 但只要这一次构建的任务名里有 Release，就在日志里大声警告**。
 * 回退是为了让没配密钥的机器照样能 `flutter run --release`（开发需要），
 * 警告是为了让「打了个假 release 包」这件事**不可能安静发生**。
 */
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
val hasReleaseSigning = keystorePropertiesFile.exists()
if (hasReleaseSigning) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}

/** 这次构建是不是在要 release 产物（任务名里带 Release 就算）。 */
val wantsRelease = gradle.startParameter.taskNames.any { it.contains("Release", ignoreCase = true) }

if (wantsRelease && !hasReleaseSigning) {
    logger.warn(
        "\n⚠️  这次是 release 构建，但找不到 android/key.properties —— **正在用 debug key 签名**。\n" +
        "    这个包：不能上架；换台机器构建出来的签名不同，装过旧包的手机必须卸载才能装。\n" +
        "    生成发布签名：node build/_make-keystore.mjs（或照 doc/release-guide.md §1 用 keytool）。\n"
    )
}

android {
    namespace = "cn.easylearn.app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // 应用身份，上架后**不能改**（改了 = 换一个应用，商店不认、旧版装不上升级包）。
        applicationId = "cn.easylearn.app.local"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // 与下方 packaging.resources.excludes 一起把产物锁在 arm64-v8a。
        // 注意：AGP 9.1 下仅这个 ndk.abiFilters 拦不住插件 AAR 自带的 .so。
        ndk {
            abiFilters += listOf("arm64-v8a")
        }
    }

    // libmpv（media_kit_libs_android_video）等插件 AAR 自带三个 ABI 的 .so；
    // `--target-platform=android-arm64` 只限制 Flutter 引擎和 Dart AOT，
    // AGP 9.1 的 ndk.abiFilters 与 resources.excludes 都拦不住 AAR 里的 .so ——
    // 必须在 MergeNativeLibs 的 jniLibs.excludes 阶段排除，否则 APK 118MB
    // （arm64 约 42MB）。列出几种匹配基准是刻意的，均不会命中 arm64-v8a。
    packaging {
        jniLibs {
            excludes += listOf(
                "lib/armeabi-v7a/**", "armeabi-v7a/**", "**/armeabi-v7a/**",
                "lib/x86/**", "x86/**", "**/x86/**",
                "lib/x86_64/**", "x86_64/**", "**/x86_64/**",
                "lib/mips/**", "mips/**", "**/mips/**",
                "lib/mips64/**", "mips64/**", "**/mips64/**",
            )
        }
    }

    signingConfigs {
        if (hasReleaseSigning) {
            create("release") {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                // storeFile 相对于**本模块**（android/app）解析，所以 key.properties 里
                // 写的是 `release-keystore.p12` 这样的文件名，不是绝对路径 ——
                // 绝对路径换台机器就指向别人家去了，而这种错**不会报错，只会签错**。
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
                // 🔴 v1 必须显式打开：AGP 在 minSdk >= 24 时**默认关掉 v1**，
                // 只签 v2。标准 Android 7.0+ 的安装器认 v2，但卓易通（鸿蒙容器）、
                // 部分国产 ROM 的「应用安装」走的仍是老路径，只读 META-INF/*.RSA ——
                // 读不到就报「该安装包未包含任何证书」。现象是**有的手机能装、有的不能**，
                // 而不是「包坏了」。v1+v2 都签才能通吃；v1 不会削弱 v2 的安全性。
                // ⚠️ AGP 9 里这两个属性标了 deprecated，但仍然是 signingConfigs DSL
                // 上唯一可用的开关（v3 属性根本不存在，写了编译就报 Unresolved reference）。
                @Suppress("DEPRECATION")
                isV1SigningEnabled = true
                @Suppress("DEPRECATION")
                isV2SigningEnabled = true
            }
        }
        // 没有 key.properties 的机器走 debug key 时同样要补 v1，
        // 否则同一份代码在不同构建机上产出的包「能不能装」不一样。
        getByName("debug") {
            @Suppress("DEPRECATION")
            isV1SigningEnabled = true
            @Suppress("DEPRECATION")
            isV2SigningEnabled = true
        }
    }

    buildTypes {
        release {
            signingConfig = if (hasReleaseSigning) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
