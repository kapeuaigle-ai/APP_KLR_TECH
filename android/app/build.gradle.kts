plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.klrtech.klr_tech_app"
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
        // Identifiant d'iGesPro sur Android — NE PLUS LE CHANGER une fois l'app
        // livrée (un autre identifiant = une autre app, sans ses données).
        // Distinct de celui de « KLR TECH - Gestion » (com.klrtech.klr_tech_app,
        // branche `klr-tech`) : sinon l'une remplacerait l'autre sur un
        // téléphone et lirait ses données. Le `namespace` ci-dessus (package
        // du code Kotlin) peut, lui, rester tel quel.
        applicationId = "com.kapeu.igespro"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}

flutter {
    source = "../.."
}
