allprojects {
    repositories {
        google()
        mavenCentral()
        // jcenter() mirror — required by disable_battery_optimization v1.1.2
        // which still declares jcenter() in its own build.gradle.
        maven { url = uri("https://jcenter.bintray.com") }
    }
}

// ── JVM Target parity fix ─────────────────────────────────────────────────────
// Forces all plugin subprojects (e.g. tflite_flutter, workmanager) to use a
// consistent JVM target, preventing the Kotlin/Java JVM incompatibility error.
subprojects {
    afterEvaluate {
        // Align Android extension compileOptions with Java 17 / Kotlin JVM_17
        extensions.findByType(com.android.build.gradle.BaseExtension::class.java)?.compileOptions {
            sourceCompatibility = JavaVersion.VERSION_17
            targetCompatibility = JavaVersion.VERSION_17
        }
        // Align Kotlin JVM target with Java source/target compatibility
        tasks.withType<org.jetbrains.kotlin.gradle.tasks.KotlinJvmCompile>().configureEach {
            compilerOptions {
                jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
            }
        }
        // Align Java compilation tasks too
        tasks.withType<JavaCompile>().configureEach {
            sourceCompatibility = JavaVersion.VERSION_17.toString()
            targetCompatibility = JavaVersion.VERSION_17.toString()
        }
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
