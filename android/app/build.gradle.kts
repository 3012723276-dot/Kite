import org.jetbrains.kotlin.gradle.dsl.JvmTarget

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.plugin.compose")
}

val kumoneVersionName = providers.gradleProperty("kumoneVersion").orElse("0.1.1-Beta2")
val kumoneVersionCode = providers.gradleProperty("kumoneVersionCode").map(String::toInt).orElse(1)
val releaseKeystorePath = providers.environmentVariable("ANDROID_KEYSTORE_PATH").orNull
val releaseKeystorePassword = providers.environmentVariable("ANDROID_KEYSTORE_PASSWORD").orNull
val releaseKeyAlias = providers.environmentVariable("ANDROID_KEY_ALIAS").orNull
val releaseKeyPassword = providers.environmentVariable("ANDROID_KEY_PASSWORD").orNull
val hasReleaseSigning = listOf(
    releaseKeystorePath,
    releaseKeystorePassword,
    releaseKeyAlias,
    releaseKeyPassword,
).all { !it.isNullOrBlank() }

// Launcher icon: reuse the exact iOS Pinely.png from the repo root so the
// Android icon matches iOS. rootProject is android/, so ../AppIcon.icon is
// the repo-root icon source. Generated into mipmap-xxxhdpi at build time
// under a unique name: the legacy Kite mipmap-*/ic_launcher_foreground.png
// files still in res/ must never shadow it (Huawei xxxhdpi picked the old
// Kite art when the names collided), so the adaptive icon foreground points
// at @mipmap/ic_launcher_pinely_foreground only.
val pinelyIconResDir = layout.buildDirectory.dir("generated/pinelyIconRes")
val copyPinelyIcon by tasks.registering(Copy::class) {
    from(rootProject.file("../AppIcon.icon/Assets/Pinely.png")) {
        rename { "ic_launcher_pinely_foreground.png" }
    }
    into(pinelyIconResDir.map { it.dir("mipmap-xxxhdpi") })
}
tasks.named("preBuild") { dependsOn(copyPinelyIcon) }

// Support / 赞赏 QR images: reuse the exact iOS imagesets from the repo so
// the WeChat / USDT codes match iOS. Binary images cannot be pushed into
// android/ through the connector, so they are copied at build time from
// the repo paths (rootProject is android/, so ../ios is the repo ios/)
// into a generated assets dir; SupportAuthorPage reads them via
// context.assets ("support-wechat.jpg" / "support-usdt-tron.jpg").
val pinelySupportAssetsDir = layout.buildDirectory.dir("generated/pinelySupportAssets")
val copySupportQr by tasks.registering(Copy::class) {
    from(
        rootProject.file(
            "../ios/KiteIOS/Assets.xcassets/SupportWeChat.imageset/support-wechat.jpg",
        ),
    )
    from(
        rootProject.file(
            "../ios/KiteIOS/Assets.xcassets/SupportUSDT.imageset/support-usdt-tron.jpg",
        ),
    )
    into(pinelySupportAssetsDir)
}
tasks.named("preBuild") { dependsOn(copySupportQr) }

android {
    namespace = "dev.yuxinqiao.kumone"
    compileSdk = 36
    ndkVersion = "29.0.14206865"

    defaultConfig {
        // Pinely Android applicationId (iOS uses sb.moe.kite; keep them
        // distinct). namespace stays dev.yuxinqiao.kumone so the UniFFI
        // bindings and R class do not break.
        applicationId = "sb.moe.pinely"
        minSdk = 26
        targetSdk = 36
        versionCode = kumoneVersionCode.get()
        versionName = kumoneVersionName.get()

        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }

    signingConfigs {
        if (hasReleaseSigning) {
            create("release") {
                storeFile = file(requireNotNull(releaseKeystorePath))
                storePassword = releaseKeystorePassword
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPassword
            }
        }
    }

    buildFeatures {
        compose = true
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            signingConfig = signingConfigs.findByName("release")
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
    }

    sourceSets {
        getByName("main") {
            // AGP 9 built-in Kotlin no longer treats AndroidSourceSet.java as a
            // Kotlin source-set alias. Register generated UniFFI Kotlin bindings
            // through AndroidSourceSet.kotlin explicitly.
            kotlin.directories += "build/generated/uniffi/kotlin"
            jniLibs.directories += "build/generated/uniffi/jniLibs"
            // Generated Pinely launcher icon (see copyPinelyIcon above);
            // same relative-path shape as the UniFFI registrations.
            res.directories += "build/generated/pinelyIconRes"
            // Generated support QR images (see copySupportQr above).
            assets.directories += "build/generated/pinelySupportAssets"
        }
    }

    packaging {
        resources.excludes += "/META-INF/{AL2.0,LGPL2.1}"
    }
}

kotlin {
    compilerOptions {
        jvmTarget.set(JvmTarget.JVM_17)
    }
}

dependencies {
    // 1.19 requires compileSdk 37; stay on the latest API-36-compatible core line
    // until Android 17 becomes a public stable SDK.
    implementation("androidx.core:core-ktx:1.18.0")
    implementation("androidx.activity:activity-compose:1.13.0")

    // Compose 1.11 stable line. Keep API 36 until Android 17 / API 37 is stable
    // so release artifacts remain buildable with a public SDK.
    val composeBom = platform("androidx.compose:compose-bom:2026.04.01")
    implementation(composeBom)
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.foundation:foundation")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.ui:ui-tooling-preview")
    debugImplementation("androidx.compose.ui:ui-tooling")

    // Soda PC scan-login: override WebView UA client-hints metadata so it
    // matches the Windows Chrome UA string (see SodaPcLogin). Pinned to
    // the 1.14 line: the metadata API exists since 1.9, and 1.14 keeps
    // the low minSdk/compileSdk floor of the current toolchain.
    implementation("androidx.webkit:webkit:1.14.0")

    implementation("androidx.media3:media3-exoplayer:1.11.0")
    implementation("androidx.media3:media3-session:1.11.0")

    // QR login only needs the encoder core, not the camera/scanner UI bundle.
    implementation("com.google.zxing:core:3.5.4")

    // UniFFI 0.32 Kotlin bindings use JNA. Keep the FFI dependency isolated to
    // Android; the shared Rust core remains independent of JNA and coroutines.
    implementation("net.java.dev.jna:jna:5.19.1@aar")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-core:1.11.0")

    // Plugin JS runtime (lx protocol): QuickJS with prebuilt .so per ABI,
    // no NDK/CMake needed in CI. Rhino cannot parse async/await.
    implementation("io.github.dokar3:quickjs-kt:1.1.4")

    testImplementation("junit:junit:4.13.2")
}
