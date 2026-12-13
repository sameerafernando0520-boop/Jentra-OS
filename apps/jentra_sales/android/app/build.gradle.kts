import com.flutter.gradle.FlutterPluginConstants.PLATFORM_ARCH_MAP

plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
}

// Every release build names its identity, as for the Employee app:
// - jentraDevelopmentRelease=true: com.jentra.sales.dev, signed with the local
//   debug key (CI and sideloaded development builds);
// - jentraProductionSigning=true: com.jentra.sales, signed with the owner's
//   upload key from the environment (scripts/sales/build_production_release.ps1).
// A release build with neither stops. It never falls back to the debug key.
val developmentRelease = providers.gradleProperty("jentraDevelopmentRelease").orNull == "true"
val productionSigning = providers.gradleProperty("jentraProductionSigning").orNull == "true"
val targetPlatforms = providers.gradleProperty("target-platform").orNull
val splitPerAbi = providers.gradleProperty("split-per-abi").orNull == "true"
if (developmentRelease && productionSigning) error("Choose one Sales signing identity.")
fun signingValue(name: String): String = providers.environmentVariable(name).orNull
    ?.takeIf { it.isNotBlank() } ?: error("Sales release signing is not configured: $name")

android {
    namespace = "com.jentra.sales"
    compileSdk = 37
    ndkVersion = flutter.ndkVersion
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    defaultConfig {
        applicationId = "com.jentra.sales"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // Package native plugins only for ABIs with a compiled Flutter engine.
        if (targetPlatforms != null && !splitPerAbi) {
            ndk.abiFilters.clear()
            ndk.abiFilters.addAll(targetPlatforms.split(',').map { PLATFORM_ARCH_MAP.getValue(it) })
        }
    }

    if (productionSigning) {
        val keystore = file(signingValue("JENTRA_SALES_KEYSTORE"))
        val alias = signingValue("JENTRA_SALES_KEY_ALIAS")
        val repositoryRoot = rootDir.resolve("../../..").canonicalFile
        if (keystore.canonicalPath.startsWith(repositoryRoot.path + File.separator)) {
            error("Sales release signing material must remain outside the repository.")
        }
        if (keystore.name.equals("debug.keystore", ignoreCase = true) ||
            alias.equals("androiddebugkey", ignoreCase = true)
        ) {
            error("The Android debug key cannot sign the Sales production identity.")
        }
        if (!keystore.isFile) error("Sales release keystore is unavailable: JENTRA_SALES_KEYSTORE")
        signingConfigs.create("salesProduction") {
            storeFile = keystore
            storeType = "PKCS12"
            // A PKCS12 upload key uses one password for the store and the key.
            storePassword = signingValue("JENTRA_SALES_SIGNING_PASSWORD")
            keyAlias = alias
            keyPassword = signingValue("JENTRA_SALES_SIGNING_PASSWORD")
        }
    }
    buildTypes {
        // Debug and profile builds (including Flutter's profile type) keep the
        // development identity, so the debug key never signs com.jentra.sales.
        configureEach {
            if (name != "release") applicationIdSuffix = ".dev"
        }
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            if (developmentRelease) {
                applicationIdSuffix = ".dev"
                signingConfig = signingConfigs.getByName("debug")
            } else if (productionSigning) {
                signingConfig = signingConfigs.getByName("salesProduction")
            } else {
                signingConfig = null
            }
        }
    }
}

// Stop before any task runs when a release build names no identity.
gradle.taskGraph.whenReady {
    if (!developmentRelease && !productionSigning &&
        allTasks.any { it.project == project && it.name.contains("Release") }
    ) {
        throw GradleException(
            "Sales release builds must name a signing identity: " +
                "-PjentraDevelopmentRelease=true or -PjentraProductionSigning=true.",
        )
    }
}

kotlin {
    compilerOptions { jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17 }
}
flutter { source = "../.." }
