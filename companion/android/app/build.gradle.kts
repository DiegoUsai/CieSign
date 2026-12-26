plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "io.github.diegousai.cie_sign_companion"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "io.github.diegousai.cie_sign_companion"
        // Android 7.0: è il minimo di Flutter 3.50 e del portachiavi (flutter_secure_storage).
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // Chiave di rilascio dalle variabili d'ambiente (i secrets di GitHub nel
    // workflow). Senza, la build di rilascio resta non firmata e non si installa:
    // la chiave di debug è uguale per tutti e non garantisce nulla.
    val releaseKeystore = System.getenv("FIRMAMI_KEYSTORE")?.takeIf { it.isNotBlank() }
    signingConfigs {
        if (releaseKeystore != null) {
            create("release") {
                storeFile = file(releaseKeystore)
                storePassword = System.getenv("FIRMAMI_KEYSTORE_PASSWORD")
                keyAlias = System.getenv("FIRMAMI_KEY_ALIAS")
                keyPassword = System.getenv("FIRMAMI_KEY_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = releaseKeystore?.let { signingConfigs.getByName("release") }
            // Codice e risorse interi finché la riduzione non è provata su un telefono.
            isMinifyEnabled = false
            isShrinkResources = false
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

dependencies {
    // Sblocco facoltativo del PIN con impronta, volto o blocco schermo (PinVault.kt).
    implementation("androidx.biometric:biometric:1.1.0")
    // Tema AppCompat: serve alla finestra dell'impronta sulle versioni di Android prima della 9.
    implementation("androidx.appcompat:appcompat:1.7.1")
}
