plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val ownerPreviewKeystore = file("${System.getProperty("user.home")}/.android/debug.keystore")

android {
    namespace = "com.aizatfir.focus_clock"
    compileSdk = 36
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        isCoreLibraryDesugaringEnabled = true
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    signingConfigs {
        getByName("debug") {
            isV1SigningEnabled = true
            isV2SigningEnabled = true
        }
        if (ownerPreviewKeystore.exists()) {
            create("ownerPreview") {
                storeFile = ownerPreviewKeystore
                storePassword = "android"
                keyAlias = "androiddebugkey"
                keyPassword = "android"
                isV1SigningEnabled = true
                isV2SigningEnabled = true
            }
        }
    }

    defaultConfig {
        applicationId = "com.aizatfir.focus_clock"
        minSdk = 24
        targetSdk = 35
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        multiDexEnabled = true
        manifestPlaceholders["appName"] = "Focus Clock"
    }

    buildTypes {
        release {
            signingConfig = if (ownerPreviewKeystore.exists()) {
                signingConfigs.getByName("ownerPreview")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.0.4")
}
