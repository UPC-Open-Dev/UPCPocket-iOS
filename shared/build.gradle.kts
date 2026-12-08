import org.jetbrains.kotlin.gradle.dsl.JvmTarget
import org.jetbrains.kotlin.gradle.plugin.mpp.apple.XCFramework

plugins {
    alias(libs.plugins.kotlin.multiplatform)
    alias(libs.plugins.kotlin.serialization)
}

// Reject unimplemented editions instead of silently producing the public binary.
val edition = providers.gradleProperty("upcpocket.edition").orElse("publicOss").get()
val overlayArgument = providers.gradleProperty("upcpocket.privateOverlayDir").orElse("").get()
require(edition == "publicOss") { "Unsupported edition: $edition" }
require(overlayArgument.isBlank()) { "An overlay cannot be supplied for the public edition" }

kotlin {
    jvm {
        compilerOptions {
            jvmTarget.set(JvmTarget.JVM_17)
        }
    }

    val frameworkName = "UPCPocketKit"
    val xcframework = XCFramework(frameworkName)
    listOf(iosArm64(), iosSimulatorArm64(), iosX64()).forEach { target ->
        target.binaries.framework {
            baseName = frameworkName
            isStatic = true
            binaryOption("bundleId", "com.upcpocket.shared.UPCPocketKit")
            freeCompilerArgs += "-Xoverride-konan-properties=minVersion.ios=15.0"
            xcframework.add(this)
        }
    }

    sourceSets {
        commonMain { kotlin.srcDir("src/publicOssCommonMain/kotlin") }
        commonTest { kotlin.srcDir("src/publicOssCommonTest/kotlin") }
        commonMain.dependencies {
            implementation(libs.upcpocket.schedule)
            implementation(libs.upcpocket.campus)
            implementation(libs.kotlinx.coroutines.core)
            implementation(libs.kotlinx.serialization.json)
            implementation(libs.kotlinx.datetime)
            implementation(libs.kotlinx.io)
        }
        commonTest.dependencies {
            implementation(kotlin("test"))
            implementation(libs.kotlinx.coroutines.test)
        }
    }
}
