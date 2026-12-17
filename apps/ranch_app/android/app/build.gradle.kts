import java.util.Properties
import java.util.Base64

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val localSigningProperties = Properties().apply {
    val propertiesFile = rootProject.file("key.properties")
    if (propertiesFile.isFile) {
        propertiesFile.inputStream().use { load(it) }
    }
}
val localSigningValues = mapOf(
    "storeFile" to (System.getenv("ANDROID_KEYSTORE_PATH") ?: localSigningProperties.getProperty("storeFile")),
    "storePassword" to (System.getenv("ANDROID_KEYSTORE_PASSWORD") ?: localSigningProperties.getProperty("storePassword")),
    "keyAlias" to (System.getenv("ANDROID_KEY_ALIAS") ?: localSigningProperties.getProperty("keyAlias")),
    "keyPassword" to (System.getenv("ANDROID_KEY_PASSWORD") ?: localSigningProperties.getProperty("keyPassword")),
)
val localSigningRequested = localSigningValues.values.any { !it.isNullOrBlank() }
val localSigningReady = localSigningValues.values.all { !it.isNullOrBlank() }
check(!localSigningRequested || localSigningReady) {
    "Test release signing needs ANDROID_KEYSTORE_PATH, ANDROID_KEYSTORE_PASSWORD, ANDROID_KEY_ALIAS, " +
        "ANDROID_KEY_PASSWORD or all matching entries in android/key.properties."
}

// 地图密钥仅来自忽略的本机配置或构建环境，不写入源码。
val localMapsProperties = Properties().apply {
    val propertiesFile = rootProject.file("local.properties")
    if (propertiesFile.isFile) propertiesFile.inputStream().use { load(it) }
}
val dartMapsKey = (project.findProperty("dart-defines") as String?)
    ?.split(",")?.mapNotNull { encoded ->
        runCatching { String(Base64.getDecoder().decode(encoded), Charsets.UTF_8) }.getOrNull()
    }?.firstOrNull { it.startsWith("GOOGLE_MAPS_API_KEY=") }?.substringAfter("=")
val mapsApiKey = (System.getenv("GOOGLE_MAPS_API_KEY")
    ?: localMapsProperties.getProperty("GOOGLE_MAPS_API_KEY")
    ?: dartMapsKey ?: "").trim()

android {
    namespace = "com.moxton.ranch.ranch_app"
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
        applicationId = "com.moxton.ranch.ranch_app"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = maxOf(flutter.minSdkVersion, 24)
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        manifestPlaceholders["GOOGLE_MAPS_API_KEY"] = mapsApiKey
        val loginHost = System.getenv("RANCH_LOGIN_HOST").orEmpty()
        require(loginHost.isEmpty() || loginHost.matches(Regex("[a-z0-9.-]+")))
        val statements = if (loginHost.isEmpty()) "[]" else
            """[{"include":"https://$loginHost/.well-known/assetlinks.json"}]"""
        resValue("string", "asset_statements", statements.replace("\"", "\\\""))
    }

    buildTypes {
        release {
            // Local test credentials come from the environment or ignored key.properties.
            signingConfig = if (localSigningReady) {
                signingConfigs.create("localTest") {
                    storeFile = file(localSigningValues.getValue("storeFile"))
                    storePassword = localSigningValues.getValue("storePassword")
                    keyAlias = localSigningValues.getValue("keyAlias")
                    keyPassword = localSigningValues.getValue("keyPassword")
                }
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    implementation("org.videolan.android:libvlc-all:3.6.2")
}
