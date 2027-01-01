import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    id("com.google.gms.google-services")
    // Après google-services, dont il dépend pour lire google-services.json.
    id("com.google.firebase.crashlytics")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Clé de signature commune à toute l'équipe : `android/key.properties` et
// `android/app/alanya-release.jks`, jamais commités (voir android/.gitignore),
// transmis de la main à la main.
//
// Une seule clé, quelle que soit la machine qui compile. Avec la clé debug de
// chaque PC, Google refusait la connexion Drive sur les APK compilés ailleurs
// (« This android application is not registered to use OAuth2.0 ») et Android
// refusait d'installer une mise à jour signée par un autre poste.
val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties().apply {
    if (keystorePropertiesFile.exists()) load(FileInputStream(keystorePropertiesFile))
}
val hasSharedKey = keystorePropertiesFile.exists()

// La CI de publication (android-release.yml) signe elle aussi avec la clé
// commune depuis le 19/11/2026, et y ajoute la rotation depuis l'ancienne clé
// (android/signing/alanya-rotation.lineage). ALANYA_DEBUG_KEYSTORE n'est plus
// fournie ; la variable reste lue pour un build ponctuel avec l'ancienne clé.
val ciKeystore = System.getenv("ALANYA_DEBUG_KEYSTORE")

// Une release sans aucune des deux clés serait signée par une clé que Google
// ne connaît pas : mieux vaut s'arrêter net que livrer un APK où Drive échoue.
gradle.taskGraph.whenReady {
    if (!hasSharedKey && ciKeystore == null && allTasks.any { it.name.contains("Release") }) {
        throw GradleException(
            "android/key.properties introuvable : la version release doit être " +
                "signée avec la clé commune d'Alanya. Demandez key.properties et " +
                "alanya-release.jks à l'équipe."
        )
    }
}

android {
    namespace = "com.alanya237.alanya"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        // Requis par flutter_local_notifications pour les APIs Java 8+ sur
        // d'anciennes versions Android.
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.alanya237.alanya"
        // Android 7.0 (API 24) au moins : exigé par pro_video_editor (retouche
        // des vidéos avant envoi, Media3 Transformer). Firebase Messaging et
        // flutter_callkit_incoming en demandaient 23.
        minSdk = maxOf(24, flutter.minSdkVersion)
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        multiDexEnabled = true
        // Phase 4 — MessagingStyle natif + actions (data-only FCM côté backend).
        manifestPlaceholders["talkyNotificationNativeV2"] = "true"
        manifestPlaceholders["talkyFlutterFcmEnabled"] = "false"
    }

    // Deux variantes (01/01/2027), à nommer à chaque build :
    //   flutter build apk --flavor apk           l'APK du site (alanyabox.com/android)
    //   flutter build appbundle --flavor play    la version Google Play
    // (`flutter run --flavor apk` en développement). Dart lit la variante
    // (appFlavor, lib/core/config/canal_app.dart) : la version Play ne montre
    // ni prix ni achat. Son manifeste (src/play/) retire l'accès à toute la
    // galerie, la gestion des médias et l'exemption d'optimisation de la
    // batterie, que Google Play n'accorde pas à une messagerie.
    flavorDimensions += "canal"
    productFlavors {
        create("apk") {
            dimension = "canal"
            // L'APK du site garde son identifiant : ceux qui l'ont installée
            // n'ont rien à réinstaller.
            applicationId = "com.alanya237.alanya"
        }
        create("play") {
            dimension = "canal"
            // Une autre application sur le téléphone, et une autre app
            // Firebase (google-services.json, lib/firebase_options.dart).
            applicationId = "com.alanyabox.com"
        }
    }

    testOptions {
        // Les stubs android.jar lèvent « not mocked » : neutralisés pour les
        // tests JVM purs (file d'actions, politique HTTP), qui n'utilisent de
        // toute façon aucune API Android.
        unitTests.isReturnDefaultValues = true
    }

    signingConfigs {
        getByName("debug") {
            // La CI désigne explicitement la clé des APK déjà installées : sur
            // le runner, Gradle ignorait ~/.android/debug.keystore et signait
            // avec une clé jetable, différente à chaque build.
            ciKeystore?.let { storeFile = file(it) }
        }
        if (hasSharedKey) {
            create("release") {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
            }
        }
    }

    buildTypes {
        debug {
            // La clé commune aussi en debug : Drive fonctionne pendant le
            // développement sur tous les postes, et passer d'une version debug
            // à une release n'oblige pas à désinstaller. Sans la clé, la clé
            // debug du poste reprend la main.
            if (hasSharedKey) signingConfig = signingConfigs.getByName("release")
        }
        release {
            // La clé commune si le poste l'a ; sinon, comme avant, la clé debug
            // (celle de la CI quand ALANYA_DEBUG_KEYSTORE la désigne).
            signingConfig = signingConfigs.getByName(if (hasSharedKey) "release" else "debug")
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )

            // Explicite, bien que ce soit déjà la valeur par défaut du plugin :
            // avec `isMinifyEnabled`, c'est cette ligne qui décide si les traces
            // de plantage seront lisibles ou non. Une régression ici serait
            // muette — le rapport continuerait d'arriver, simplement
            // indéchiffrable.
            configure<com.google.firebase.crashlytics.buildtools.gradle.CrashlyticsExtension> {
                mappingFileUploadEnabled = true
            }
        }
    }

}

flutter {
    source = "../.."
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    implementation(platform("com.google.firebase:firebase-bom:33.7.0"))
    implementation("com.google.firebase:firebase-messaging")
    implementation("androidx.core:core-ktx:1.15.0")
    // Sonde de santé du magasin chiffré au démarrage (SecureStorageRepair).
    // Même version que celle embarquée par flutter_secure_storage, qui la
    // déclare en `implementation` : elle n'est donc pas sur notre classpath de
    // compilation sans cette ligne.
    implementation("androidx.security:security-crypto:1.1.0-alpha06")
    // Compression des vidéos avant envoi (VideoTranscodeBridge) : réduction en
    // 720p, débit fixé, H.264 ou HEVC, HDR converti. Même version que la
    // media3-exoplayer embarquée par video_player_android : deux versions de
    // media3-common sur le même classpath ne cohabitent pas.
    val media3Version = "1.9.2"
    implementation("androidx.media3:media3-transformer:$media3Version")
    implementation("androidx.media3:media3-effect:$media3Version")
    implementation("androidx.media3:media3-common:$media3Version")
    // Tests JVM purs (aucun impact APK). `org.json:json` fournit la vraie
    // implémentation à la place des stubs android.jar, qui lèvent sinon
    // « not mocked » sur JSONArray/JSONObject.
    // Documents sensibles : la signature incrustée aux quatre bords d'une vidéo
    // (`SignatureVideo.kt`). Media3 Transformer réencode avec un calque
    // (`media3-effect`).
    //
    // ⚠️ LA VERSION DOIT RESTER CELLE QUE `pro_video_editor` IMPOSE DÉJÀ (son
    // android/build.gradle : media3 1.10.1, qui l'emporte aussi sur le 1.9.2
    // de `video_player_android`) : deux versions de Media3, et Gradle en
    // choisit une que l'autre n'attend pas. À revérifier à chaque montée.
    implementation("androidx.media3:media3-transformer:1.10.1")
    implementation("androidx.media3:media3-effect:1.10.1")
    // `androidx.annotation.OptIn`, pour déclarer l'usage des API « instables »
    // de Media3 sans que le contrôle d'Android (lint) refuse la construction.
    implementation("androidx.annotation:annotation-experimental:1.4.1")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20240303")
}

// Cible Java 17 du code Kotlin. compilerOptions et non kotlinOptions dans
// android { } : les Flutter récents (Kotlin Gradle Plugin 2.2+) refusent
// l'ancienne écriture (13/11/2026).
kotlin {
    compilerOptions {
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
    }
}
