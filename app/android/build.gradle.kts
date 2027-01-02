import com.android.build.api.variant.LibraryAndroidComponentsExtension

allprojects {
    repositories {
        google()
        mavenCentral()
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

/**
 * Lets calls play in two channels, which placing people needs. flutter_webrtc can do that only
 * without its echo removal. PlacedVoices.kt sets the property before the first call.
 */
abstract class PlayInStereo : DefaultTask() {
    @get:InputFile
    @get:PathSensitive(PathSensitivity.NONE)
    abstract val original: RegularFileProperty

    @get:OutputDirectory
    abstract val changed: DirectoryProperty

    @TaskAction
    fun change() {
        val parts = original.get().asFile.readText().split(BEFORE)
        check(parts.size == 2) { "flutter_webrtc has changed. Look at PlayInStereo again." }
        val file = changed.get().file("com/cloudwebrtc/webrtc/MethodCallHandlerImpl.java").asFile
        file.parentFile.mkdirs()
        file.writeText(parts.joinToString("$BEFORE.setUseStereoOutput(Boolean.getBoolean(\"null9.stereo\"))"))
    }

    private companion object {
        const val BEFORE = ".setUseLowLatency(useLowLatency)"
    }
}

project(":flutter_webrtc") {
    plugins.withId("com.android.library") {
        val file = file("src/main/java/com/cloudwebrtc/webrtc/MethodCallHandlerImpl.java")
        val playInStereo = tasks.register<PlayInStereo>("playInStereo") { original = file }
        extensions.configure<LibraryAndroidComponentsExtension> {
            onVariants { it.sources.java?.addGeneratedSourceDirectory(playInStereo) { task -> task.changed } }
        }
        tasks.withType<JavaCompile>().configureEach { exclude { it.file == file } }
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
