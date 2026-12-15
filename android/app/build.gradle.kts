import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val signingProperties = Properties()
val signingPropertiesFile = rootProject.file("key.properties")
if (signingPropertiesFile.exists()) {
    signingPropertiesFile.inputStream().use(signingProperties::load)
}

val releaseStorePath =
    System.getenv("ANDROID_KEYSTORE_PATH") ?: signingProperties.getProperty("storeFile")
val releaseStorePassword =
    System.getenv("ANDROID_KEYSTORE_PASSWORD") ?: signingProperties.getProperty("storePassword")
val releaseKeyAlias =
    System.getenv("ANDROID_KEY_ALIAS") ?: signingProperties.getProperty("keyAlias")
val releaseKeyPassword =
    System.getenv("ANDROID_KEY_PASSWORD") ?: signingProperties.getProperty("keyPassword")
val hasReleaseSigning = listOf(
    releaseStorePath,
    releaseStorePassword,
    releaseKeyAlias,
    releaseKeyPassword,
).all { !it.isNullOrBlank() }
val releaseBuildRequested = gradle.startParameter.taskNames.any {
    it.contains("release", ignoreCase = true)
}
check(!releaseBuildRequested || hasReleaseSigning) {
    "Release signing is not configured. Set ANDROID_KEYSTORE_PATH, " +
        "ANDROID_KEYSTORE_PASSWORD, ANDROID_KEY_ALIAS and ANDROID_KEY_PASSWORD."
}

android {
    namespace = "com.memo.memo_app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = "28.2.13676358"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
        isCoreLibraryDesugaringEnabled = true
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_11.toString()
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.memo.memo_app"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // 单架构包中的第三方原生库也必须匹配 Flutter 引擎的架构。
        if (providers.gradleProperty("target-platform").orNull == "android-arm64" &&
            providers.gradleProperty("split-per-abi").orNull != "true"
        ) {
            ndk {
                abiFilters.clear()
                abiFilters.add("arm64-v8a")
            }
        }
    }

    signingConfigs {
        create("release") {
            if (hasReleaseSigning) {
                storeFile = rootProject.file(releaseStorePath!!)
                storePassword = releaseStorePassword!!
                keyAlias = releaseKeyAlias!!
                keyPassword = releaseKeyPassword!!
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("release")
            // 仅在明确制作迁移恢复包时启用调试。
            isDebuggable = providers.gradleProperty("memoRecoveryDebuggable").orNull == "true"
        }
    }
}

flutter {
    source = "../.."
}

// Archive only at build time. The installer uses the verified APK without rebuilding it.
if (System.getProperty("os.name").startsWith("Windows") &&
    providers.gradleProperty("target-platform").orNull == "android-arm64" &&
    providers.gradleProperty("split-per-abi").orNull != "true" &&
    providers.gradleProperty("memoRecoveryDebuggable").orNull != "true"
) {
    val archiveRelease = tasks.register<Exec>("archiveMemoArm64Release") {
        onlyIf {
            val assembly = tasks.named("assembleRelease").get().state
            assembly.executed && assembly.failure == null && (!assembly.skipped || assembly.upToDate)
        }
        commandLine(
            "powershell.exe", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "RemoteSigned",
            "-File", rootProject.file("../scripts/archive-android-release.ps1").absolutePath
        )
    }
    tasks.matching { it.name == "assembleRelease" }.configureEach { finalizedBy(archiveRelease) }
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
