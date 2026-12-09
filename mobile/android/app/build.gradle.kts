import groovy.json.JsonSlurper
import java.io.File

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
    id("com.google.gms.google-services") apply false
}

android {
    namespace = "com.example.onraasta"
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
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.example.onraasta"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
    }
}

fun hasUsableFirebaseConfig(config: File, appId: String?): Boolean = runCatching {
    val root = JsonSlurper().parse(config) as Map<*, *>
    val project = root["project_info"] as Map<*, *>
    if (project["project_number"].toString().toLongOrNull() == null ||
        (project["project_id"] as? String).isNullOrBlank()) return@runCatching false
    val clients = root["client"] as List<*>
    clients.any { value ->
        val client = value as? Map<*, *> ?: return@any false
        val info = client["client_info"] as? Map<*, *> ?: return@any false
        val androidInfo = info["android_client_info"] as? Map<*, *> ?: return@any false
        val keys = client["api_key"] as? List<*>
        androidInfo["package_name"] == appId &&
            !(info["mobilesdk_app_id"] as? String).isNullOrBlank() &&
            keys.orEmpty().any { key ->
                !((key as? Map<*, *>)?.get("current_key") as? String).isNullOrBlank()
            }
    }
}.getOrDefault(false)

val firebaseConfig = file("google-services.json")
if (firebaseConfig.isFile && hasUsableFirebaseConfig(firebaseConfig, android.defaultConfig.applicationId)) {
    apply(plugin = "com.google.gms.google-services")
} else {
    logger.warn("OnRaasta: app/google-services.json is missing or invalid for com.example.onraasta. Android push is disabled.")
}

flutter {
    source = "../.."
}

dependencies {
    implementation("com.microsoft.onnxruntime:onnxruntime-android:1.23.2")
}
