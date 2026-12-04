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
                    url = uri("https://raw.githubusercontent.com/dlam12138/UPCPocketCore/5bcf21988f45b569217cf5ccdc7f91efac8228ef/maven")
                }
            }
            filter { includeGroup("io.github.dlam12138.upcpocket") }
        }
        mavenCentral()
    }
}

rootProject.name = "UPCPocket-iOS"
include(":shared")
