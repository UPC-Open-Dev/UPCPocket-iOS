pluginManagement {
    repositories {
        gradlePluginPortal()
        mavenCentral()
    }
}

dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        exclusiveContent {
            forRepository {
                maven {
                    name = "upcPocketCore"
                    url = uri("https://raw.githubusercontent.com/dlam12138/UPCPocketCore/f0c9aa0fd1df68d46c868228c4a35612b50fea9c/maven")
                }
            }
            filter { includeGroup("io.github.dlam12138.upcpocket") }
        }
        mavenCentral()
    }
}

rootProject.name = "UPCPocket-iOS"
include(":shared")
