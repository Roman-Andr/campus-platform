import java.util.Base64

plugins {
    id("com.android.application")
    id("com.google.gms.google-services") apply false
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Firebase configuration is supplied by the Android deployment.
if (file("google-services.json").isFile) {
    apply(plugin = "com.google.gms.google-services")
}

dependencies {
    implementation("com.google.firebase:firebase-messaging:26.0.2")
}

// Flutter passes --dart-define values to Gradle in this encoded property.
val campusDomain = providers.gradleProperty("dart-defines").orElse("").get()
    .split(",")
    .filter { it.isNotEmpty() }
    .map { String(Base64.getDecoder().decode(it), Charsets.UTF_8) }
    .lastOrNull { it.startsWith("CAMPUS_DOMAIN=") }
    ?.substringAfter("=")
    ?.takeIf { it.isNotEmpty() }
    ?: "campus.romanandr.ru"
require(Regex("[A-Za-z0-9.-]+").matches(campusDomain)) {
    "CAMPUS_DOMAIN must be a hostname without a scheme, port, or path"
}

val releaseKeystore = providers.environmentVariable("CAMPUS_ANDROID_KEYSTORE").orNull

android {
    namespace = "io.github.romanandr.campus"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "io.github.romanandr.campus"
        manifestPlaceholders["campusDomain"] = campusDomain.lowercase()
        // Android 8.0 (ТЗ п. 5.4).
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (releaseKeystore != null) {
            create("distribution") {
                storeFile = file(releaseKeystore)
                storeType = "PKCS12"
                storePassword = providers.environmentVariable("ANDROID_KEYSTORE_PASSWORD").get()
                keyPassword = providers.environmentVariable("ANDROID_KEY_PASSWORD").get()
                keyAlias = providers.environmentVariable("ANDROID_KEY_ALIAS").get()
            }
        }
    }

    buildTypes {
        release {
            // Keep local `flutter run --release` working without a distribution key.
            signingConfig = signingConfigs.getByName(
                if (releaseKeystore == null) "debug" else "distribution"
            )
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
