pluginManagement {
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}
dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        google()
        mavenCentral()
    }
}

rootProject.name = "SecretVault"

// Pure-Kotlin crypto/domain module. It is an included build so it can be built and
// unit-tested on any JVM without the Android SDK: `./gradlew -p vault-core test`.
includeBuild("vault-core")
include(":app")
