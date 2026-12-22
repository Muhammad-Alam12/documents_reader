import java.util.Base64
import java.util.Properties

// Values passed with --dart-define / --dart-define-from-file reach Gradle as
// the base64-encoded, comma-separated "dart-defines" property. Read the
// AdMob App ID from there so it can be swapped without editing code.
fun dartDefine(name: String): String? {
    val raw = project.findProperty("dart-defines") as String? ?: return null
    return raw.split(",").mapNotNull {
        try {
            String(Base64.getDecoder().decode(it), Charsets.UTF_8)
        } catch (e: IllegalArgumentException) {
            null
        }
    }.firstOrNull { it.startsWith("$name=") }?.substringAfter("=")
}

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.docuai.docu_ai"
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // Play Store package name. Never change it: Play treats a new id as
        // a different app, and installed copies would not update.
        applicationId = "com.docuai.docu_ai"
        // Android 7.0+ (ML Kit, Syncfusion and the Ads SDK need 21-24).
        minSdk = 24
        // Google Play requires API 35+ for new apps and updates; Flutter
        // 3.50 defaults to 36. Never let a toolchain change lower it.
        targetSdk = maxOf(flutter.targetSdkVersion, 36)
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // Google's TEST App ID unless ADMOB_ANDROID_APP_ID is defined.
        manifestPlaceholders["admobAppId"] =
            dartDefine("ADMOB_ANDROID_APP_ID")?.takeIf { it.isNotBlank() }
                ?: "ca-app-pub-3940256099942544~3347511713"
    }

    // One fixed key for every build, so a new APK installs as an update
    // over the old one and the user's library and settings are kept. (Debug
    // keys differ per machine, which forced an uninstall and lost all data.)
    // It also signs the release App Bundle (.aab) uploaded to Play, where
    // it acts as the upload key (Play App Signing re-signs for delivery).
    val releaseSigning = Properties().apply {
        val f = file("release-signing.properties")
        if (f.exists()) f.inputStream().use { load(it) }
    }
    signingConfigs {
        create("release") {
            if (releaseSigning.isNotEmpty()) {
                storeFile = file(releaseSigning.getProperty("storeFile"))
                storePassword = releaseSigning.getProperty("storePassword")
                keyAlias = releaseSigning.getProperty("keyAlias")
                keyPassword = releaseSigning.getProperty("keyPassword")
                storeType = releaseSigning.getProperty("storeType")
            }
        }
    }

    buildTypes {
        release {
            signingConfig =
                if (releaseSigning.isNotEmpty()) signingConfigs.getByName("release")
                else signingConfigs.getByName("debug")
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
    }

    // Smaller APK file: store the native libraries (libapp, libflutter)
    // compressed instead of page-aligned and uncompressed. The download is
    // roughly 10 MB smaller; Android unpacks them once at install.
    packaging {
        jniLibs {
            useLegacyPackaging = true
        }
    }
}

// On-device OCR uses the Google Play services copy of ML Kit's Latin text
// model instead of bundling its own 11 MB native pipeline and models in the
// APK. Same com.google.mlkit.vision.text API, so the plugin works unchanged.
// Play services downloads the model at install (see the
// com.google.mlkit.vision.DEPENDENCIES meta-data in AndroidManifest.xml);
// until it is ready, OcrService falls back to AI reading.
configurations.all {
    exclude(group = "com.google.mlkit", module = "text-recognition")
}

dependencies {
    implementation("com.google.android.gms:play-services-mlkit-text-recognition:19.0.1")
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
