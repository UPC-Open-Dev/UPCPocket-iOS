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
                    url = uri("https://raw.githubusercontent.com/dlam12138/UPCPocketCore/90479f9d64125f7c3731810bf4be5ed7d6c9f069/maven")
                }
            }
            filter { includeGroup("io.github.dlam12138.upcpocket") }
        }
        mavenCentral()
    }
}

rootProject.name = "UPCPocket-iOS"
include(":shared")
