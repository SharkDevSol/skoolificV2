import java.util.Properties

plugins {
    id("com.android.application")
    // FCM push notifications (Google services) — versioned here, applied below
    id("com.google.gms.google-services") version "4.4.2" apply false
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.skoolific.staff"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = "28.2.13676358"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.skoolific.staff"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildFeatures {
        resValues = true
    }

    flavorDimensions += "school"
    productFlavors {
        create("iqra") {
            dimension = "school"
            applicationId = "com.skoolific.staff"
            resValue("string", "app_name", "IQRA Staff")
        }
        create("bilal") {
            dimension = "school"
            applicationId = "com.skoolific.bilalstaff"
            resValue("string", "app_name", "Bilal Staff")
        }
        create("noble") {
            dimension = "school"
            applicationId = "com.skoolific.noblestaff"
            resValue("string", "app_name", "Noble Staff")
        }
        create("hadraawi") {
            dimension = "school"
            applicationId = "com.skoolific.hadraawistaff"
            resValue("string", "app_name", "HADRAAWI Staff")
        }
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
            // Sign with the upload key for Google Play (falls back to debug
            // signing when key.properties is missing, so --release still runs)
            val keystorePropertiesFile = rootProject.file("key.properties")
            signingConfig = if (keystorePropertiesFile.exists())
                signingConfigs.getByName("upload")
            else
                signingConfigs.getByName("debug")
            // strip debug symbols from native libs (libflutter.so 165MB -> 12MB);
            // SYMBOL_TABLE keeps .sym metadata out of the delivered ABIs but
            // satisfies the Flutter appbundle debug-symbol verification.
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
// Bilal Staff has no separate Firebase google-services client in this project.
// Skip the Google Services plugin for Bilal builds (the app handles missing
// Firebase gracefully and still supports manual/foreground refresh).
val isBilalBuild = gradle.startParameter.taskNames.any { it.contains("Bilal", ignoreCase = true) }
if (!project.hasProperty("noFirebase") && !isBilalBuild) {
    apply(plugin = "com.google.gms.google-services")
}
