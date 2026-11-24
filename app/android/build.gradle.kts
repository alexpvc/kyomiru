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
// Some older plugins (e.g. install_plugin, used by the extension engine) don't
// declare a namespace, which newer Android build tools require. Fill it in from
// the plugin's own AndroidManifest package so we never have to edit the plugin.
subprojects {
    pluginManager.withPlugin("com.android.library") {
        val android = extensions.findByName("android") ?: return@withPlugin
        val getNs = android.javaClass.methods.firstOrNull { it.name == "getNamespace" }
        val setNs = android.javaClass.methods.firstOrNull {
            it.name == "setNamespace" && it.parameterCount == 1
        }
        if (getNs == null || setNs == null || getNs.invoke(android) != null) {
            return@withPlugin
        }
        val manifest = file("src/main/AndroidManifest.xml")
        val pkg = if (manifest.exists()) {
            Regex("package=\"([^\"]+)\"").find(manifest.readText())?.groupValues?.get(1)
        } else {
            null
        }
        setNs.invoke(android, pkg ?: "fix.${project.name.replace('-', '_')}")
    }
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
