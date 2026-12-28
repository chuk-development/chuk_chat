import java.util.Base64
import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Firebase (push notifications) is optional: the plugin is applied only when
// android/app/google-services.json is present. Without the file the build is
// unchanged and the app runs with push off (Firebase.initializeApp() fails
// and services/notifications/push_service.dart treats that as "no push").
// To turn push on: drop google-services.json from the Firebase console into
// android/app/ — nothing else changes.
if (file("google-services.json").exists()) {
    apply(plugin = "com.google.gms.google-services")
}

// Keystore configuration priority:
// 1. Environment variables (for CI/CD: GitHub Actions, etc.)
// 2. key.properties file (for local development)
// 3. Debug keystore fallback (for development without release keystore)

val useEnvVars = System.getenv("ANDROID_KEYSTORE_PATH") != null
val isCiBuild = System.getenv("CI")?.equals("true", ignoreCase = true) == true
val enableR8ForRelease =
    (project.findProperty("enableR8") as String?)?.toBooleanStrictOrNull() ?: isCiBuild

val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties()
if (!useEnvVars && keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

// The Dart defines of this build (--dart-define and --dart-define-from-file).
// Flutter hands them to Gradle as the project property `dart-defines`: a
// comma-separated list of base64("KEY=value"). A later entry wins, as it does
// for Dart's String.fromEnvironment.
val dartDefines: Map<String, String> =
    ((project.findProperty("dart-defines") as String?) ?: "")
        .split(",")
        .filter { it.isNotBlank() }
        .mapNotNull { entry ->
            runCatching {
                String(Base64.getDecoder().decode(entry.trim()), Charsets.UTF_8)
            }.getOrNull()
        }
        .mapNotNull { pair ->
            val eq = pair.indexOf('=')
            if (eq > 0) pair.substring(0, eq) to pair.substring(eq + 1) else null
        }
        .toMap()

// Voice calls (FEATURE_VOICE_CALL, lib/voice/incoming/): flutter_callkit_incoming
// is linked into every build, so its manifest is gated here instead. With the
// flag, src/voiceCall/ is merged on top of the main manifest (singleTask, the
// notification buttons, the call service without the camera type); without
// it, src/voiceCallOff/ takes out every permission and component only the
// plugin adds. A build without the flag has the manifest it had before.
val voiceCall = dartDefines["FEATURE_VOICE_CALL"] == "true"

// In-app updates (kFeatureSelfUpdate in platform_config.dart, same rule): the
// install permission and the APK file provider are in src/selfUpdate/. The Play
// build (FEATURE_PAYMENTS_DIRECT=false) must not have them.
val selfUpdate =
    (dartDefines["FEATURE_SELF_UPDATE"] ?: dartDefines["FEATURE_PAYMENTS_DIRECT"] ?: "true") == "true"

// Kotlin 2.2 removed the `kotlinOptions` block inside `android {}`; the JVM
// target now goes through the top-level Kotlin `compilerOptions` DSL.
kotlin {
    compilerOptions {
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
    }
}

android {
    namespace = "dev.chuk.chat"
    // Bumped from flutter.compileSdkVersion (36) to 37: flutter_secure_storage
    // 11 and permission_handler_android 14 both require Android SDK 37. AGP 9
    // reports it as "android-37.0" (platform folder android-37.0).
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    // Compress native .so libraries inside the APK instead of storing them
    // uncompressed. Trades a slightly larger install / marginally slower first
    // launch (libs are extracted once) for a much smaller APK download — the
    // ~40 MB of libapp/libflutter/libpdfium/libsqlite compress to roughly half.
    // Right choice for direct (non-Play-Store) APK distribution.
    packaging {
        jniLibs {
            useLegacyPackaging = true
        }
    }

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "dev.chuk.chat"
        // scripts/perf_bench.sh installs its benchmark app NEXT TO the real
        // one (dev.chuk.chat.perf). Never set this for a build that ships.
        (project.findProperty("benchIdSuffix") as String?)?.let {
            applicationIdSuffix = it
        }
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = maxOf(flutter.minSdkVersion, 23)
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        // Keep APKs to the ABIs Flutter was asked for. Flutter's
        // --target-platform limits the Dart/engine output, but transitive
        // Android libraries may still ship their prebuilt binaries for every
        // ABI unless Gradle filters them. The phone is arm64 and the local
        // emulator is x86_64, so follow the request instead of pinning one ABI.
        val abiForTarget = mapOf(
            "android-arm" to "armeabi-v7a",
            "android-arm64" to "arm64-v8a",
            "android-x64" to "x86_64",
        )
        val requestedAbis = (project.findProperty("target-platform") as String?)
            ?.split(",")
            ?.mapNotNull { abiForTarget[it.trim()] }
            ?.takeIf { it.isNotEmpty() }
            ?: listOf("arm64-v8a")
        // --split-per-abi (the release CI) makes Flutter set splits.abi, and
        // AGP rejects ndk.abiFilters next to it; the splits already limit
        // each APK to one ABI.
        val splitPerAbi = (project.findProperty("split-per-abi") as String?)
            ?.toBoolean() == true
        if (!splitPerAbi) {
            ndk {
                abiFilters += requestedAbis
            }
        }
    }

    signingConfigs {
        create("release") {
            if (useEnvVars) {
                // CI/CD: Use environment variables
                storeFile = file(System.getenv("ANDROID_KEYSTORE_PATH")!!)
                storePassword = System.getenv("ANDROID_KEYSTORE_PASSWORD")!!
                keyPassword = System.getenv("ANDROID_KEY_PASSWORD")!!
                keyAlias = System.getenv("ANDROID_KEY_ALIAS")!!
            } else if (keystorePropertiesFile.exists()) {
                // Local development: Use key.properties
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                keyAlias = keystoreProperties["keyAlias"] as String
            }
        }
    }

    buildTypes {
        release {
            // R8: Code shrinking, optimization, resource shrinking (NO obfuscation)
            // Local default: disabled for faster release builds.
            // CI default: enabled. Override with -PenableR8=true/false.
            isMinifyEnabled = enableR8ForRelease
            isShrinkResources = enableR8ForRelease
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )

            signingConfig = if (useEnvVars || keystorePropertiesFile.exists()) {
                signingConfigs.getByName("release")
            } else {
                // Fallback to debug signing if no keystore configured
                signingConfigs.getByName("debug")
            }
        }
    }
}

androidComponents {
    onVariants { variant ->
        val overlay = if (voiceCall) "src/voiceCall" else "src/voiceCallOff"
        variant.sources.manifests.addStaticManifestFile(
            file("$overlay/AndroidManifest.xml").absolutePath,
        )
        if (selfUpdate) {
            variant.sources.manifests.addStaticManifestFile(
                file("src/selfUpdate/AndroidManifest.xml").absolutePath,
            )
        }
    }
}

flutter {
    source = "../.."
}

// unifiedpush_android (org.unifiedpush.android:connector 3.1.x) depends on the
// JVM artifact com.google.crypto.tink:tink; flutter_secure_storage depends on
// tink-android. Both hold the same classes, so checkReleaseDuplicateClasses
// fails. tink-android is the Android build of the same library: use it for both.
configurations.configureEach {
    resolutionStrategy.dependencySubstitution {
        substitute(module("com.google.crypto.tink:tink"))
            .using(module("com.google.crypto.tink:tink-android:1.23.0"))
            .because("tink and tink-android hold the same classes")
    }
}

dependencies {
    testImplementation("junit:junit:4.13.2")
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    // ShortcutManagerCompat / Person for the share sheet's Direct Share
    // contacts (share/ShareBridge.kt).
    implementation("androidx.core:core-ktx:1.16.0")
}

// Flutter's pub-get registrant lists integration_test (a dev plugin).
// Release compile does not put that package on the classpath, so javac
// fails. Drop the stale registration just before Java compile.
fun stripStaleIntegrationTestRegistrant() {
    val registrant = file("src/main/java/io/flutter/plugins/GeneratedPluginRegistrant.java")
    if (!registrant.exists()) return
    val original = registrant.readText()
    val cleaned =
        original.replace(
            Regex(
                """\n    try \{\n      flutterEngine\.getPlugins\(\)\.add\(new dev\.flutter\.plugins\.integration_test\.IntegrationTestPlugin\(\)\);\n    \} catch \(Exception e\) \{\n      Log\.e\(TAG, "Error registering plugin integration_test, dev\.flutter\.plugins\.integration_test\.IntegrationTestPlugin", e\);\n    \}""",
            ),
            "",
        )
    if (cleaned != original) {
        registrant.writeText(cleaned)
    }
}

tasks.configureEach {
    if (name.contains("compile") && name.contains("JavaWithJavac")) {
        doFirst { stripStaleIntegrationTestRegistrant() }
    }
}
