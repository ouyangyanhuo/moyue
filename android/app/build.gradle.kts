import com.flutter.gradle.tasks.FlutterTask
import groovy.json.JsonOutput
import groovy.json.JsonSlurper

plugins {
    id("com.android.application")
    // Flutter Gradle 插件必须在 Android 和 Kotlin Gradle 插件之后应用。
    id("dev.flutter.flutter-gradle-plugin")
}

// 从环境变量读取发布签名配置（由 GitHub Actions 等 CI 注入）。
// 未配置时回退到 debug 签名，便于本地运行与未签名构建。
val keystorePath = providers.environmentVariable("KEYSTORE_PATH").orNull
val keystorePassword = providers.environmentVariable("KEYSTORE_PASSWORD").orNull
val releaseKeyAlias = providers.environmentVariable("KEY_ALIAS").orNull
val releaseKeyPassword = providers.environmentVariable("KEY_PASSWORD").orNull
val hasReleaseSigning = listOf(keystorePath, keystorePassword, releaseKeyAlias, releaseKeyPassword)
    .all { !it.isNullOrBlank() }

android {
    namespace = "com.moyue.application"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    externalNativeBuild {
        cmake {
            path = file("../../native/moyue_core/CMakeLists.txt")
            version = "3.22.1"
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO：请指定你自己的唯一 Application ID
        //（https://developer.android.com/studio/build/application-id.html）。
        applicationId = "com.moyue.application"
        // 你可以根据应用程序需求更新以下值。
        // 更多信息请参见：https://flutter.dev/to/review-gradle-config。
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // 使用 pubspec.yaml 中的版本号。使用拆分 APK 时，Flutter 会自动加上 1000 * ABI_VERSION。
        //（https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions）
        // 构建时指定 `-P force-version-code-ignoring-abi=true` 参数，
        // 可以强制使用 versionCode 的值。
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseSigning) {
            create("release") {
                storeFile = file(keystorePath!!)
                storePassword = keystorePassword
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPassword
            }
        }
    }

    buildTypes {
        release {
            // 已配置签名环境变量（KEYSTORE_PATH 等，由 CI 注入）时使用正式签名，
            // 否则使用 debug 密钥签名，方便本地运行和未签名构建。
            signingConfig = if (hasReleaseSigning) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

// highlighting 内部也会读取全量语言表。只在发布构建的副本中过滤，保留 Pub 缓存和开发环境。
val dartTool = file("../../.dart_tool")
val releasePackages = dartTool.resolve("moyue_android_release.json")
val prepareHighlighting = tasks.register<Sync>("prepareReleaseHighlighting") {
    val languages = """
        plaintext bash shell powershell c cpp csharp cmake makefile go rust java kotlin
        scala groovy gradle dart swift objectivec python python-repl ruby php lua r matlab
        javascript typescript css scss xml handlebars graphql markdown latex json yaml
        ini properties sql diff dockerfile nginx http protobuf glsl wasm x86asm
    """.trim().split(Regex("\\s+")).toSet()
    val packages = dartTool.resolve("package_config.json")
    val config = JsonSlurper().parse(packages) as Map<*, *>
    @Suppress("UNCHECKED_CAST")
    val entries = config["packages"] as List<MutableMap<String, String>>
    val highlighting = entries.single { it["name"] == "highlighting" }
    val source = File(packages.toURI().resolve(highlighting.getValue("rootUri")))
    val output = layout.buildDirectory.dir("highlighting").get().asFile

    inputs.file(packages)
    inputs.property("languages", languages)
    outputs.file(releasePackages)
    from(source.resolve("lib"))
    into(output.resolve("lib"))
    filesMatching("languages/all.dart") {
        filter { line: String ->
            val id = when {
                line.startsWith("import '") -> line.substringAfter("'").substringBefore(".dart")
                line.trimStart().startsWith("'") -> line.substringAfter("'").substringBefore("'")
                else -> null
            }
            line.takeIf { id == null || id.startsWith("../") || id in languages }
        }
    }
    doLast {
        highlighting["rootUri"] = output.toURI().toString()
        releasePackages.writeText(JsonOutput.toJson(config))
    }
}

androidComponents.onVariants(androidComponents.selector().withBuildType("release")) {
    // 单独构建 Debug 或 Profile 时，Flutter 不会注册 Release 编译任务。
    tasks.withType<FlutterTask>().configureEach {
        if (name != "compileFlutterBuildRelease") return@configureEach
        dependsOn(prepareHighlighting)
        inputs.file(releasePackages)
        extraFrontEndOptions = listOfNotNull(
            extraFrontEndOptions, "--packages=${releasePackages.absolutePath}"
        ).joinToString(",")
    }
}

dependencies {
    val media3 = "1.11.1"
    implementation("androidx.media3:media3-exoplayer:$media3")
    implementation("androidx.media3:media3-exoplayer-hls:$media3")
    implementation("androidx.media3:media3-exoplayer-dash:$media3")
    implementation("androidx.media3:media3-session:$media3")
}
