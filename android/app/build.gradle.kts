plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Set by CI, or locally by whoever owns the release key.
val releaseKeystore: String? = System.getenv("LANDROP_KEYSTORE")

android {
    namespace = "io.github.e3fko.landrop"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "io.github.e3fko.landrop"
        // Scoped storage as used here (MediaStore.Downloads) starts with Android 10.
        minSdk = 29
        // From 37 on, local network access needs a runtime permission.
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (releaseKeystore != null) {
            create("release") {
                storeFile = file(releaseKeystore)
                storePassword = System.getenv("LANDROP_KEYSTORE_PASSWORD")
                keyAlias = System.getenv("LANDROP_KEY_ALIAS")
                keyPassword = System.getenv("LANDROP_KEY_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName(if (releaseKeystore != null) "release" else "debug")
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
