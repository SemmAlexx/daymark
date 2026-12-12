plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "dev.semmalexx.daymark"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "dev.semmalexx.daymark"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    val localStore = System.getenv("DAYMARK_KEYSTORE")
    if (localStore != null) {
        signingConfigs.create("portfolio") {
            storeFile = file(localStore)
            storePassword = System.getenv("DAYMARK_STORE_PASSWORD")
            keyAlias = "daymark-demo"
            keyPassword = System.getenv("DAYMARK_STORE_PASSWORD")
        }
    }
    buildTypes {
        release {
            // The documented build helper uses a dedicated local portfolio signing key.
            signingConfig = signingConfigs.findByName("portfolio") ?: signingConfigs.getByName("debug")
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
