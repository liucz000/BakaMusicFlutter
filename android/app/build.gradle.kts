import java.io.FileInputStream
import java.util.Properties
import java.util.zip.ZipFile
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream
import java.security.KeyStore
import java.security.PrivateKey
import java.security.cert.X509Certificate
import com.android.apksig.ApkSigner

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android plugin.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release credentials stay outside source control. key.properties is the
// preferred local source; CI can provide the same values through environment
// variables without materialising a secret file.
val releaseSigning = Properties()
val releaseSigningFile = rootProject.file("key.properties")
if (releaseSigningFile.isFile) {
    FileInputStream(releaseSigningFile).use(releaseSigning::load)
}

fun releaseSecret(propertyName: String, environmentName: String): String? =
    releaseSigning.getProperty(propertyName)?.takeIf(String::isNotBlank)
        ?: System.getenv(environmentName)?.takeIf(String::isNotBlank)

val releaseStoreFile = releaseSecret("storeFile", "BAKA_ANDROID_STORE_FILE")
val releaseStorePassword = releaseSecret("storePassword", "BAKA_ANDROID_STORE_PASSWORD")
val releaseKeyAlias = releaseSecret("keyAlias", "BAKA_ANDROID_KEY_ALIAS")
val releaseKeyPassword = releaseSecret("keyPassword", "BAKA_ANDROID_KEY_PASSWORD")
val hasReleaseSigning =
    listOf(releaseStoreFile, releaseStorePassword, releaseKeyAlias, releaseKeyPassword)
        .all { !it.isNullOrBlank() }

// Normal Android uses SurfaceView. Keep the old TextureView workaround available
// explicitly for affected containers, without guessing from manufacturer/model.
val mainRenderMode = providers.gradleProperty("bakaMainRenderMode").getOrElse("surface")
require(mainRenderMode in setOf("surface", "texture")) {
    "bakaMainRenderMode must be surface or texture (was '$mainRenderMode')."
}

android {
    namespace = "cc.baka.music"
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    buildFeatures {
        buildConfig = true
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "cc.baka.music"
        minSdk = flutter.minSdkVersion
        targetSdk = 37
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        buildConfigField("boolean", "BAKA_TEXTURE_RENDERING", (mainRenderMode == "texture").toString())
        testInstrumentationRunner = providers.gradleProperty("bakaInstrumentationRunner")
            .getOrElse("cc.baka.music.OriginalSourceRecoveryInstrumentation")

    }

    signingConfigs {
        if (hasReleaseSigning) {
            create("release") {
                storeFile = rootProject.file(requireNotNull(releaseStoreFile))
                storePassword = requireNotNull(releaseStorePassword)
                keyAlias = requireNotNull(releaseKeyAlias)
                keyPassword = requireNotNull(releaseKeyPassword)
                enableV1Signing = true
                enableV2Signing = true
                enableV3Signing = true
                enableV4Signing = true
            }
        }
    }

    buildTypes {
        debug {
            // Use the same long-lived identity for development and releases.
            if (hasReleaseSigning) {
                signingConfig = signingConfigs.getByName("release")
            }
        }
        release {
            // R8 performs Java/Kotlin shrinking, optimisation and obfuscation;
            // the resource shrinker removes resources made unreachable by R8.
            isMinifyEnabled = true
            isShrinkResources = true
            isDebuggable = false
            isJniDebuggable = false
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )

            // AGP strips packaged native libraries and emits a separate native
            // symbol archive for crash symbolication.
            ndk {
                debugSymbolLevel = "FULL"
            }

            if (hasReleaseSigning) {
                signingConfig = signingConfigs.getByName("release")
            }
        }
    }

    packaging {
        dex {
            useLegacyPackaging = true
        }
        jniLibs {
            // Distribution APKs favour download size over direct mmap of .so.
            useLegacyPackaging = true
            // ARM32 is supported by the release Rust bridge. Keep x86 excluded;
            // x86_64 remains available for explicit local emulator builds.
            excludes += setOf("lib/x86/**")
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

// Flutter packages prebuilt jniLibs; it does not run Cargo. In particular an
// old x86_64 library silently treated `auto` as native while ARM64 worked.
val verifyPluginRuntime by tasks.registering {
    val requestedAbis = providers.gradleProperty("target-platform").orNull?.split(",")?.mapNotNull {
        mapOf("android-arm64" to "arm64-v8a", "android-arm" to "armeabi-v7a", "android-x64" to "x86_64")[it]
    }
    val libraries = fileTree("src/main/jniLibs") {
        if (requestedAbis.isNullOrEmpty()) include("**/libbaka_ffi.so")
        else requestedAbis.forEach { include("$it/libbaka_ffi.so") }
    }
    inputs.files(libraries)
    doLast {
        check(!libraries.isEmpty) { "Build Rust Android libraries before packaging." }
        libraries.forEach { library ->
            val symbols = library.readBytes().toString(Charsets.ISO_8859_1)
            check(symbols.contains("[plugin-runtime:v2-only]") && symbols.contains("baka_restore_plugins")) {
                "Stale plugin runtime: $library. Run scripts/build-plugin-android.ps1 before packaging."
            }
            check(!symbols.contains("[plugin-kind:auto]") && !symbols.contains("[plugin-buffer:node-6.0.3]")) {
                "Legacy plugin runtime remains in $library. Rebuild Rust Android libraries before packaging."
            }
            check(listOf("nativeCreate", "nativeDecode", "nativeChannelMask", "nativeRelease").all { method ->
                symbols.contains("Java_com_ryanheise_just_1audio_BakaAc4Decoder_$method")
            }) { "AC-4 decoder missing from $library. Rebuild Rust Android libraries before packaging." }
            check(listOf("nativeCreate", "nativeDecode", "nativeRelease").all { method ->
                symbols.contains("Java_com_ryanheise_just_1audio_BakaAv3aDecoder_$method")
            } && listOf("nativeCreate", "nativeRequest", "nativeAccept", "nativeInfo", "nativeRange", "nativeTime", "nativeChannelMask", "nativeRelease").all { method ->
                symbols.contains("Java_com_ryanheise_just_1audio_BakaAv3aExtractor_$method")
            }) { "AV3A runtime missing from $library. Rebuild Rust Android libraries before packaging." }
            check(listOf("baka_platforms", "baka_reload_plugins", "baka_lyric_scene_create")
                .none(symbols::contains)) {
                "Retired or archived FFI packaged in $library. Rebuild with default Cargo features."
            }
            check(listOf("nativeEnabled", "nativeCreate", "nativeProcess", "nativeRelease").all { method ->
                symbols.contains("Java_com_ryanheise_just_1audio_BakaEffectsAudioSink_$method")
            }) { "Audio effects runtime missing from $library. Rebuild Rust Android libraries before packaging." }
        }
    }
}
tasks.named("preBuild") { dependsOn(verifyPluginRuntime) }

val verifyAv3aAssets by tasks.registering {
    val model = file("src/main/assets/av3a/model.bin")
    val lsf = file("src/main/assets/av3a/lsf.bin")
    inputs.files(model, lsf)
    doLast {
        check(model.isFile && model.length() in 1..(32L * 1024 * 1024) && lsf.isFile && lsf.length() == 43976L) {
            "AV3A assets missing. Run scripts/prepare-av3a-assets.py --source <asset directory> before packaging."
        }
    }
}
tasks.named("preBuild") { dependsOn(verifyAv3aAssets) }

// AGP always exempts common image/media extensions from compression. Finish
// release APKs here, BEFORE Flutter copies them and before release archiving.
// Never edit a signed ZIP without re-signing it. Bundle outputs are untouched.
tasks.matching { it.name == "packageRelease" }.configureEach {
    doLast {
        val apkDirectory = layout.buildDirectory.dir("outputs/apk/release").get().asFile
        val zipalign = File(android.sdkDirectory, "build-tools/${android.buildToolsVersion}/zipalign" +
            if (System.getProperty("os.name").lowercase().contains("windows")) ".exe" else "")
        check(zipalign.isFile) { "Missing zipalign: $zipalign" }
        apkDirectory.walkTopDown().filter { it.isFile && it.extension == "apk" }.toList().forEach { apk ->
            val work = temporaryDir.resolve(apk.nameWithoutExtension).apply { mkdirs() }
            val compressed = work.resolve("compressed.apk")
            val aligned = work.resolve("aligned.apk")
            val finished = work.resolve("finished.apk")
            val before = apk.length()
            ZipFile(apk).use { source ->
                ZipOutputStream(compressed.outputStream().buffered()).use { output ->
                    output.setLevel(9)
                    source.entries().asSequence().forEach { entry ->
                        val name = entry.name
                        val signature = name.startsWith("META-INF/", ignoreCase = true) &&
                            (name.equals("META-INF/MANIFEST.MF", ignoreCase = true) ||
                                name.substringAfterLast('.').uppercase() in setOf("SF", "RSA", "DSA", "EC"))
                        if (!signature) {
                            val replacement = ZipEntry(name).apply {
                                time = entry.time
                                // Resource table and ART profiles require direct file access.
                                method = if (name == "resources.arsc" || name == "assets/dexopt/baseline.prof" ||
                                    name == "assets/dexopt/baseline.profm" || entry.isDirectory)
                                    ZipEntry.STORED else ZipEntry.DEFLATED
                                if (method == ZipEntry.STORED) {
                                    size = entry.size
                                    compressedSize = entry.size
                                    crc = entry.crc
                                }
                            }
                            output.putNextEntry(replacement)
                            source.getInputStream(entry).use { it.copyTo(output) }
                            output.closeEntry()
                        }
                    }
                }
            }
            fun align(vararg arguments: String) {
                val process = ProcessBuilder(listOf(zipalign.absolutePath) + arguments).inheritIO().start()
                check(process.waitFor() == 0) { "zipalign failed for ${apk.name}" }
            }
            align("-f", "4", compressed.absolutePath, aligned.absolutePath)
            if (hasReleaseSigning) {
                val keyStore = KeyStore.getInstance(rootProject.file(requireNotNull(releaseStoreFile)),
                    requireNotNull(releaseStorePassword).toCharArray())
                val key = keyStore.getKey(releaseKeyAlias, requireNotNull(releaseKeyPassword).toCharArray()) as PrivateKey
                val certificates = keyStore.getCertificateChain(releaseKeyAlias).map { it as X509Certificate }
                val signer = ApkSigner.SignerConfig.Builder(requireNotNull(releaseKeyAlias), key, certificates).build()
                ApkSigner.Builder(listOf(signer)).setInputApk(aligned).setOutputApk(finished)
                    .setV1SigningEnabled(true).setV2SigningEnabled(true).setV3SigningEnabled(true)
                    .setV4SigningEnabled(true).setV4SignatureOutputFile(work.resolve("finished.apk.idsig"))
                    .build().sign()
                val result = com.android.apksig.ApkVerifier.Builder(finished).build().verify()
                check(result.isVerified) { "Recompressed APK signature verification failed: ${result.errors}" }
            } else {
                aligned.copyTo(finished, overwrite = true)
            }
            align("-c", "4", finished.absolutePath)
            ZipFile(finished).use { result ->
                check(result.getEntry("resources.arsc").method == ZipEntry.STORED)
                result.entries().asSequence().filter { !it.isDirectory && !it.name.startsWith("META-INF/") &&
                    it.name != "resources.arsc" && !it.name.startsWith("assets/dexopt/") }.forEach {
                    check(it.method == ZipEntry.DEFLATED) { "Unexpected STORE entry: ${it.name}" }
                }
            }
            finished.copyTo(apk, overwrite = true)
            if (hasReleaseSigning) work.resolve("finished.apk.idsig").copyTo(File(apk.path + ".idsig"), overwrite = true)
            logger.lifecycle("Full APK compression: ${apk.name}: $before -> ${apk.length()} bytes")
        }
    }
}

// Pure JVM checks for SAF provider metadata normalization.
dependencies {
    implementation("io.github.proify.lyricon:provider:0.1.85")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.robolectric:robolectric:4.17")
    androidTestImplementation(project(":just_audio"))
    androidTestImplementation("androidx.media3:media3-exoplayer:1.11.1")
}
