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
                    url = uri("https://raw.githubusercontent.com/dlam12138/UPCPocketCore/6abfb207d68ce19bd27aa05b3cd620ac5d62795d/maven")
                }
            }
            filter { includeGroup("io.github.dlam12138.upcpocket") }
        }
        mavenCentral()
    }
}

rootProject.name = "UPCPocket-iOS"
include(":shared")
