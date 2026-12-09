import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
val hasReleaseKeystore = keystorePropertiesFile.exists()
if (hasReleaseKeystore) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}

android {
    namespace = "com.routewise.routewise"
    compileSdk = 37
    buildToolsVersion = "36.0.0"
    ndkVersion = "30.0.16248370"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.routewise.routewise"
        minSdk = maxOf(flutter.minSdkVersion, 24)
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseKeystore) {
            create("release") {
                val storeFilePath = keystoreProperties.getProperty("storeFile")?.trim()
                    ?: error("Missing 'storeFile' in android/key.properties")
                val resolvedStoreFile = file(storeFilePath)
                require(resolvedStoreFile.exists()) {
                    "Release keystore file not found at '$storeFilePath'. Check android/key.properties."
                }
                storeFile = resolvedStoreFile
                storePassword = keystoreProperties.getProperty("storePassword")
                    ?: error("Missing 'storePassword' in android/key.properties")
                keyAlias = keystoreProperties.getProperty("keyAlias")
                    ?: error("Missing 'keyAlias' in android/key.properties")
                keyPassword = keystoreProperties.getProperty("keyPassword")
                    ?: error("Missing 'keyPassword' in android/key.properties")
            }
        }
    }

    buildTypes {
        release {
            if (!hasReleaseKeystore) {
                // Fail fast only when a release task is actually requested.
                gradle.taskGraph.whenReady {
                    val runningRelease = allTasks.any {
                        it.name.contains("Release", ignoreCase = true)
                    }
                    if (runningRelease) {
                        error(
                            "Release signing is not configured. Create mobile/android/key.properties " +
                                "(see key.properties.example) pointing to your permanent release keystore."
                        )
                    }
                }
            } else {
                signingConfig = signingConfigs.getByName("release")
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

dependencies {
    implementation(platform("com.google.firebase:firebase-bom:33.10.0"))
    implementation("com.google.firebase:firebase-auth")
    implementation("androidx.credentials:credentials:1.5.0")
    implementation("androidx.credentials:credentials-play-services-auth:1.5.0")
    implementation("com.google.android.libraries.identity.googleid:googleid:1.1.1")
}

// Apply Google Services automatically once the developer places google-services.json
// from their Firebase Spark project (excluded from Git; Guest Mode works without it).
if (file("google-services.json").exists()) {
    apply(plugin = "com.google.gms.google-services")
}
