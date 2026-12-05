import java.util.Base64

plugins {
    id("com.android.application")
    // START: FlutterFire Configuration
    id("com.google.gms.google-services")
    // END: FlutterFire Configuration
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val localVisionPilot = providers.gradleProperty("dart-defines").orNull
    ?.split(",")
    ?.any { token ->
        Base64.getDecoder().decode(token).decodeToString() in setOf(
            "USE_LOCAL_VISION_PILOT=true",
            "USE_EXTERNAL_DEMO_VISION=true"
        )
    } == true

android {
    namespace = "com.example.smart_constat"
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
        applicationId = "com.example.smart_constat"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = if (localVisionPilot) maxOf(flutter.minSdkVersion, 26) else flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    if (localVisionPilot) {
        // Document scanning uses the local server in this build. Keep the
        // inactive legacy plugin APIs available without bundling their OCR runtime.
        packaging.jniLibs.excludes.add("**/libmlkit_google_ocr_pipeline.so")
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}

dependencies {
    if (localVisionPilot) {
        // The separate accident-description feature still uses entity extraction.
        implementation("com.google.mlkit:entity-extraction:16.0.0-beta6")
    }
}

flutter {
    source = "../.."
}
