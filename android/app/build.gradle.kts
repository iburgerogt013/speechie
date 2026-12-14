plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "org.speechie.speechie"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "org.speechie.speechie"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = maxOf(flutter.minSdkVersion, 24)
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        externalNativeBuild {
            cmake {
                val cmakeArgs = mutableListOf("-DSPEECHIE_BUILD_TESTS=OFF")
                System.getenv("SPEECHIE_ENABLE_WHISPER")?.takeIf { it.isNotBlank() }?.let {
                    cmakeArgs.add("-DSPEECHIE_ENABLE_WHISPER=$it")
                }
                System.getenv("SPEECHIE_ENABLE_LLAMA")?.takeIf { it.isNotBlank() }?.let {
                    cmakeArgs.add("-DSPEECHIE_ENABLE_LLAMA=$it")
                }
                System.getenv("SPEECHIE_ENABLE_SHERPA")?.takeIf { it.isNotBlank() }?.let {
                    cmakeArgs.add("-DSPEECHIE_ENABLE_SHERPA=$it")
                }
                System.getenv("SPEECHIE_SHERPA_DIR")?.takeIf { it.isNotBlank() }?.let {
                    cmakeArgs.add("-DSPEECHIE_SHERPA_DIR=$it")
                }
                arguments(*cmakeArgs.toTypedArray())
            }
        }
    }

    externalNativeBuild {
        cmake {
            path = file("../../native/speechie_core/CMakeLists.txt")
        }
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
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
    implementation("androidx.appcompat:appcompat:1.7.0")
}
