plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.compose.compiler)
}

android {
    namespace = "com.graphiteglasses.app"
    compileSdk {
        version = release(37) { minorApiLevel = 1 }
    }
    defaultConfig {
        applicationId = "com.graphiteglasses.app"
        minSdk = 33
        targetSdk = 36
        versionCode = 1
        versionName = "0.1"
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    buildFeatures { compose = true }
    // The glasses link is shared with the real app.
    sourceSets["main"].kotlin.directories.add("../../app/modules/graphite/android/src/main/link")
}

kotlin { jvmToolchain(17) }

// The tests compare against the shared files and, when it is built, talk to the pretend glasses.
tasks.withType<Test>().configureEach {
    val root = rootDir.parentFile
    inputs.files("$root/protocol/test-frames.bin", "$root/simulator/Sources", "$root/lukas-kit/Sources")
    systemProperty("graphite.root", root.path)
    testLogging { events("passed", "skipped", "failed"); exceptionFormat = org.gradle.api.tasks.testing.logging.TestExceptionFormat.FULL }
}

dependencies {
    implementation(platform(libs.compose.bom))
    implementation(libs.compose.material3)
    implementation(libs.activity.compose)
    testImplementation(libs.junit)
}
