plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "io.github.sinoffate.null9"
    // YubiKit needs 37, and Flutter's own is still 36. This changes nothing about which
    // phones the app runs on.
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "io.github.sinoffate.null9"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // The part in C++ that places voices. ndkBuild comes with the NDK, and CMake would not.
    externalNativeBuild {
        // Flutter names an empty CMake project here when Gradle runs without the flutter command,
        // so that the NDK gets downloaded. ndkBuild does that too, and only one of the two may stand.
        cmake {
            path = null
        }
        ndkBuild {
            path = file("src/main/jni/Android.mk")
        }
    }

    packaging {
        // Compresses the libraries in the APK, which makes it less than half as large. The app
        // comes from GitHub, not from a store that would compress it on the way.
        jniLibs {
            useLegacyPackaging = true
        }
    }

    buildTypes {
        release {
            // Test builds only. Releases need a key of their own.
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    // Only to compile ScreenShare.kt. The app gets it with flutter_webrtc, whose build.gradle
    // says which version.
    compileOnly("io.github.webrtc-sdk:android:150.7871.10")
    // Security keys at sign-in. Update the hashes in gradle/verification-metadata.xml too.
    implementation("com.yubico.yubikit:android:3.4.0")
    implementation("com.yubico.yubikit:fido:3.4.0")
    implementation("com.yubico.yubikit:piv:3.4.0")
}

flutter {
    source = "../.."
}
