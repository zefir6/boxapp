plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.plugin.compose")
    id("org.jetbrains.kotlin.plugin.serialization")
}

android {
    namespace = "app.boxapp"
    compileSdk { version = release(37) { minorApiLevel = 1 } }

    defaultConfig {
        applicationId = "app.boxapp.android"
        minSdk = 28
        targetSdk = 36
        versionCode = 1
        versionName = "1.0"
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }
    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"))
        }
    }
    buildFeatures { compose = true; buildConfig = true }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    testOptions.unitTests.isReturnDefaultValues = true
}

/** Downloads the pinned Privatemode SDK (shared with the iOS app) and packs it as assets/privatemode. */
abstract class PrivatemodeAssets @Inject constructor(private val exec: ExecOperations, private val files: FileSystemOperations) : DefaultTask() {
    @get:InputFile abstract val script: RegularFileProperty
    @get:Internal abstract val vendor: DirectoryProperty
    @get:OutputDirectory abstract val output: DirectoryProperty

    @TaskAction fun run() {
        exec.exec { commandLine(script.get().asFile.path) }
        files.sync { from(vendor); into(output.dir("privatemode")) }
    }
}

/** Debug builds carry ../.env to prefill the connection. Release builds never do; -PwithoutDevEnv leaves it out too. */
abstract class DevEnvAssets : DefaultTask() {
    @get:InputFiles abstract val env: ConfigurableFileCollection
    @get:OutputDirectory abstract val output: DirectoryProperty

    @TaskAction fun run() {
        val target = output.file("dev.env").get().asFile
        target.delete()
        env.files.firstOrNull { it.exists() }?.copyTo(target)
    }
}

val privatemodeAssets = tasks.register<PrivatemodeAssets>("privatemodeAssets") {
    script = file("../../scripts/fetch-privatemode.sh")
    vendor = file("../../Vendor/privatemode")
}
val devEnvAssets = tasks.register<DevEnvAssets>("devEnvAssets") {
    if (!project.hasProperty("withoutDevEnv")) env.from("../../.env")
}
androidComponents.onVariants { variant ->
    variant.sources.assets?.addGeneratedSourceDirectory(privatemodeAssets, PrivatemodeAssets::output)
    if (variant.buildType == "debug") variant.sources.assets?.addGeneratedSourceDirectory(devEnvAssets, DevEnvAssets::output)
}

tasks.withType<Test>().configureEach {
    // Server tests depend on the outside world, so an earlier result says nothing.
    outputs.upToDateWhen { false }
}

dependencies {
    val bom = platform("androidx.compose:compose-bom:2026.12.00")
    implementation(bom)
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-extended:1.7.8")
    implementation("androidx.activity:activity-compose:1.13.1")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.11.1")
    implementation("androidx.camera:camera-camera2:1.7.0")
    implementation("androidx.camera:camera-view:1.7.0")
    implementation("androidx.webkit:webkit:1.18.0")
    implementation("androidx.work:work-runtime-ktx:2.12.0")
    implementation("com.squareup.okhttp3:okhttp:5.5.1")
    implementation("com.google.zxing:core:3.6.0")
    implementation("org.jetbrains.kotlinx:kotlinx-serialization-json:1.13.0")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.11.0")

    testImplementation("junit:junit:4.13.2")

    androidTestImplementation(bom)
    androidTestImplementation("androidx.compose.ui:ui-test-junit4")
    androidTestImplementation("androidx.test.ext:junit:1.3.0")
    androidTestImplementation("androidx.test:rules:1.7.0")
    debugImplementation("androidx.compose.ui:ui-test-manifest")
}
