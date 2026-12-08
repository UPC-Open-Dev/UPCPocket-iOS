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
                    url = uri("https://raw.githubusercontent.com/dlam12138/UPCPocketCore/5eaf49d67d4d463144094b24e5321ea8f69c41f9/maven")
                }
            }
            filter { includeGroup("io.github.dlam12138.upcpocket") }
        }
        mavenCentral()
    }
}

rootProject.name = "UPCPocket-iOS"
include(":shared")
