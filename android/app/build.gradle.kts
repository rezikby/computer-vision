plugins {
    id("com.android.application")
    // START: FlutterFire Configuration
    id("com.google.gms.google-services")
    // END: FlutterFire Configuration
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val liteRtAar by configurations.creating {
    isCanBeConsumed = false
    isCanBeResolved = true
    isTransitive = false
}

dependencies {
    add(liteRtAar.name, "com.google.ai.edge.litert:litert:2.4.1@aar")
}

val liteRtJniCompatDir = layout.buildDirectory.dir("generated/litert-jni-compat")
val prepareLiteRtJniCompat by tasks.registering(Sync::class) {
    from({ zipTree(liteRtAar.singleFile) }) {
        include("jni/**/libLiteRt.so")
        eachFile {
            path = path
                .removePrefix("jni/")
                .replace("libLiteRt.so", "libtensorflowlite_jni.so")
        }
        includeEmptyDirs = false
    }
    into(liteRtJniCompatDir)
}

android {
    namespace = "com.example.cctv"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.example.cctv"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 29
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
    }

    sourceSets.getByName("main").jniLibs.srcDir(liteRtJniCompatDir.get().asFile)
}

tasks.named("preBuild").configure {
    dependsOn(prepareLiteRtJniCompat)
}

configurations.configureEach {
    resolutionStrategy.eachDependency {
        if (
            requested.group == "com.google.ai.edge.litert" &&
            requested.name in setOf("litert", "litert-gpu")
        ) {
            useVersion("2.4.1")
            because("The exported YOLO model requires LiteRT 2.3.0 or newer")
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
