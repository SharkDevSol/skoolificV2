import java.util.Properties

plugins {
    id("com.android.application")
    // FCM push notifications (Google services) — versioned here, applied below
    id("com.google.gms.google-services") version "4.4.2" apply false
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.skoolific.guardian"
    compileSdk = 36
    ndkVersion = "28.2.13676358"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.skoolific.guardian"
        minSdk = flutter.minSdkVersion
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        resValue("string", "app_name", "IQRA Parent")
    }

    flavorDimensions += "school"
    productFlavors {
        create("iqra") {
            dimension = "school"
            applicationId = "com.skoolific.guardian"
            resValue("string", "app_name", "IQRA Parent")
        }
        create("noble") {
            dimension = "school"
            applicationId = "com.skoolific.nobleparent"
            resValue("string", "app_name", "Noble Parent")
        }
        create("hadraawi") {
            dimension = "school"
            applicationId = "com.skoolific.hadraawiparent"
            resValue("string", "app_name", "HADRAAWI Parent")
        }
    }

    buildFeatures {
        resValues = true
    }

    signingConfigs {
        create("upload") {
            // Google Play upload key (from key.properties)
            val keystoreProperties = Properties()
            val keystorePropertiesFile = rootProject.file("key.properties")
            if (keystorePropertiesFile.exists()) {
                keystorePropertiesFile.inputStream().use { keystoreProperties.load(it) }
            }
            storeFile = file(keystoreProperties["storeFile"] as String)
            storePassword = keystoreProperties["storePassword"] as String
            keyAlias = keystoreProperties["keyAlias"] as String
            keyPassword = keystoreProperties["keyPassword"] as String
        }
    }

    packagingOptions {
        // FIX: the engine artifact (libflutter.so) ships unstripped (165MB);
        // AGP 9 keeps symbols by default. Strip everything on release:
        jniLibs {
            keepDebugSymbols -= "**/*.so"
        }
    }

    buildTypes {
        release {
            val keystorePropertiesFile = rootProject.file("key.properties")
            signingConfig = if (keystorePropertiesFile.exists())
                signingConfigs.getByName("upload")
            else
                signingConfigs.getByName("debug")
            isMinifyEnabled = false
            isShrinkResources = false
            ndk { debugSymbolLevel = "SYMBOL_TABLE" }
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

// 6.2: FCM — the firebase_messaging Flutter plugin brings the native library;
// we only apply the google-services plugin to read google-services.json.
if (!project.hasProperty("noFirebase")) {
    apply(plugin = "com.google.gms.google-services")
}
