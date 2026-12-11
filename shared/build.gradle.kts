import java.util.Properties
import org.jetbrains.kotlin.gradle.dsl.JvmTarget
import org.jetbrains.kotlin.gradle.plugin.mpp.NativeBuildType
import org.jetbrains.kotlin.gradle.plugin.mpp.apple.XCFramework

plugins {
    alias(libs.plugins.kotlin.multiplatform)
    alias(libs.plugins.kotlin.serialization)
}

val edition = providers.gradleProperty("upcpocket.edition").orElse("publicOss").get()
require(edition in setOf("publicOss", "privateFull")) { "Unsupported edition: $edition" }
val overlayArgument = providers.gradleProperty("upcpocket.privateOverlayDir").orNull
val overlay = if (edition == "publicOss") {
    require(overlayArgument.isNullOrBlank()) { "An overlay cannot be supplied for the public edition" }
    null
} else {
    val path = overlayArgument ?: run {
        val localFile = rootProject.file("local.properties")
        val local = Properties().apply { if (localFile.isFile) localFile.inputStream().use { load(it) } }
        local.getProperty("upcpocket.privateOverlayDir")
    }
    require(!path.isNullOrBlank()) { "privateFull requires an overlay directory" }
    val overlayRoot = rootProject.file(path).resolve("overlay")
    val marker = overlayRoot.resolve("COMPLETE")
    require(marker.isFile && marker.useLines { it.firstOrNull() } == "upcpocket-ios-overlay-v1") {
        "privateFull requires a complete overlay marker"
    }
    val resources = overlayRoot.resolve("iosApp/Resources")
    val required = listOf(
        resources.resolve("CampusMapResources").resolve("campus_" + "map.json"),
        *listOf("A", "B", "Page5").map { resources.resolve("Zhuoyue" + "Floor" + it + ".json") }.toTypedArray(),
        overlayRoot.parentFile.resolve("iosApp/project.private.yml"),
    )
    require(required.all { it.isFile }) { "privateFull overlay is missing a required resource or project" }
    val base = overlayRoot.resolve("shared/src")
    for (name in listOf("commonMain", "iosMain", "jvmMain")) {
        require(base.resolve("$name/kotlin").isDirectory) { "Required overlay directory missing: $name/kotlin" }
    }
    layout.buildDirectory.set(layout.projectDirectory.dir("build-privateFull"))
    base
}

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
            if (buildType == NativeBuildType.RELEASE) binaryOption("smallBinary", "true")
            freeCompilerArgs += "-Xoverride-konan-properties=minVersion.ios=15.0"
            xcframework.add(this)
        }
    }

    applyDefaultHierarchyTemplate()

    sourceSets {
        for (name in listOf("commonMain", "commonTest", "iosMain", "iosTest", "jvmMain", "jvmTest")) {
            val dir = if (overlay == null) "src/publicOss${name.replaceFirstChar { it.uppercase() }}/kotlin"
                else overlay.resolve("$name/kotlin")
            getByName(name).kotlin.srcDir(dir)
        }
        commonMain.dependencies {
            if (edition == "privateFull") {
                implementation("io.ktor:ktor-client-core:3.4.4")
            }
            implementation(libs.upcpocket.schedule)
            implementation(libs.upcpocket.campus)
            implementation(libs.kotlinx.coroutines.core)
            implementation(libs.kotlinx.serialization.json)
            implementation(libs.kotlinx.datetime)
            implementation(libs.kotlinx.io)
        }
        commonTest.dependencies {
            if (edition == "privateFull") implementation("io.ktor:ktor-client-mock:3.4.4")
            implementation(kotlin("test"))
            implementation(libs.kotlinx.coroutines.test)
        }
        if (edition == "privateFull") {
            jvmTest { resources.srcDir(overlay!!.parentFile.parentFile.resolve("iosApp/Resources")) }
            jvmMain.dependencies { implementation("io.ktor:ktor-client-cio:3.4.4") }
            iosMain.dependencies { implementation("io.ktor:ktor-client-darwin:3.4.4") }
        }
    }
}
