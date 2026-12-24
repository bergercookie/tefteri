plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "dev.bergercookie.tefteri"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "dev.bergercookie.tefteri"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // Release signing reads the keystore from the environment (CI secrets, see
    // docs/developer/releases.md). Without TEFTERI_KEYSTORE the release build uses the
    // debug keys, so `flutter run --release` still works on a developer machine.
    val keystore = System.getenv("TEFTERI_KEYSTORE")
    signingConfigs {
        if (keystore != null) {
            create("release") {
                storeFile = file(keystore)
                storePassword = System.getenv("TEFTERI_KEYSTORE_PASSWORD")
                keyAlias = System.getenv("TEFTERI_KEY_ALIAS")
                keyPassword = System.getenv("TEFTERI_KEY_PASSWORD")
            }
        }
    }

    // The widget tests run on the JVM with Robolectric and need the resources of the app.
    testOptions {
        unitTests.isIncludeAndroidResources = true
    }

    buildTypes {
        release {
            signingConfig =
                if (keystore != null) {
                    signingConfigs.getByName("release")
                } else {
                    signingConfigs.getByName("debug")
                }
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

// The unit tests include the assets of the app, which Flutter copies in its own task.
tasks.configureEach {
    if (name == "packageDebugUnitTestForUnitTest") {
        dependsOn("copyFlutterAssetsDebug")
    }
}

dependencies {
    // The rows of the agenda widget go with the widget itself, also before Android 12.
    implementation("androidx.core:core-remoteviews:1.1.0")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.robolectric:robolectric:4.14.1")
    testImplementation("androidx.test:core:1.6.1")
}
