package com.moyue.application

import android.app.WallpaperManager
import android.app.ActivityManager
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.View
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private var editorKeyboardObserver: EditorKeyboardObserver? = null
    private val incomingFilesExecutor = Executors.newSingleThreadExecutor()
    private val incoming = IncomingFileBridge(this, incomingFilesExecutor)
    private val images = ImageCompressionWorker()

    // Access the clipboard only after an explicit user paste action.
    private fun readEditorClipboard(result: MethodChannel.Result) {
        val clipboard = getSystemService(CLIPBOARD_SERVICE) as android.content.ClipboardManager
        val item = clipboard.primaryClip?.takeIf { it.itemCount > 0 }?.getItemAt(0)
        val uri = item?.uri
        if (uri == null || uri.scheme != "content") {
            result.success(item?.htmlText?.let { mapOf("html" to it) })
            return
        }
        incomingFilesExecutor.execute {
            val payload = runCatching {
                val suffix = when (contentResolver.getType(uri)) {
                    "image/jpeg" -> "jpg"
                    "image/png" -> "png"
                    "image/webp" -> "webp"
                    "image/gif" -> "gif"
                    else -> return@runCatching null
                }
                val data = contentResolver.openInputStream(uri)?.use { input ->
                    val buffer = ByteArray(32768)
                    val output = ByteArrayOutputStream()
                    while (true) {
                        val count = input.read(buffer)
                        if (count < 0) break
                        if (output.size() + count > 25 * 1024 * 1024) return@runCatching null
                        output.write(buffer, 0, count)
                    }
                    output.toByteArray()
                } ?: return@runCatching null
                mapOf("bytes" to data, "name" to "clipboard.$suffix")
            }.getOrNull()
            runOnUiThread { result.success(payload) }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT in Build.VERSION_CODES.R..Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            // Keep Flutter full-bleed across IME transitions on Android 11-14
            // (Android 15+ enables edge-to-edge by default), avoiding abrupt
            // windowBackground flashes behind the IME and enabling per-frame
            // WindowInsetsAnimation progress.
            @Suppress("DEPRECATION")
            window.setDecorFitsSystemWindows(false)
        }
        requestHighRefreshRate()
        incoming.capture(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        incoming.capture(intent)
    }

    override fun onResume() {
        super.onResume()
        requestHighRefreshRate()
    }

    override fun onDestroy() {
        editorKeyboardObserver?.dispose()
        incoming.unbind()
        incomingFilesExecutor.shutdownNow()
        images.dispose()
        super.onDestroy()
    }

    private fun requestHighRefreshRate() {
        val maximum = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            display?.supportedModes?.maxOfOrNull { it.refreshRate } ?: 120f
        } else {
            @Suppress("DEPRECATION")
            (windowManager.defaultDisplay?.refreshRate ?: 60f)
        }
        val attributes = window.attributes
        attributes.preferredRefreshRate = maximum
        window.attributes = attributes
        if (Build.VERSION.SDK_INT >= 35) {
            window.decorView.requestedFrameRate = View.REQUESTED_FRAME_RATE_CATEGORY_HIGH
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        flutterEngine.plugins.add(DocumentPlaybackPlugin())
        editorKeyboardObserver = EditorKeyboardObserver(
            this, flutterEngine.dartExecutor.binaryMessenger
        )
        incoming.bind(flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.moyue.application/storage"
        ).setMethodCallHandler { call, result ->
            if (call.method == "externalFilesDir") {
                result.success(getExternalFilesDir(null)?.absolutePath)
            } else {
                result.notImplemented()
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.moyue.application/system"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "editorClipboard" -> readEditorClipboard(result)
                "editorKeyboardEventsSupported" ->
                    result.success(Build.VERSION.SDK_INT >= Build.VERSION_CODES.R)
                "restartApp" -> {
                    result.success(true)
                    Handler(Looper.getMainLooper()).post {
                        // recreate() 在部分定制 Android 系统上会把 FlutterActivity
                        // 从任务栈移除而不重新创建，用户会直接回到桌面。重新建立应用
                        // 的根任务可稳定启动新的 FlutterEngine，同时不结束应用进程。
                        val restartIntent = Intent.makeRestartActivityTask(componentName)
                        startActivity(restartIntent)
                        @Suppress("DEPRECATION")
                        overridePendingTransition(0, 0)
                        // 立即结束旧实例：两个 FlutterEngine 并存会在着色器编译
                        // 与首帧渲染上互相争抢，表现为切换墨模式时界面卡死。
                        finish()
                    }
                }
                "systemAppearance" -> {
                    val supported = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S
                    val seed = if (supported) resolveDynamicSeedColor() else null
                    result.success(
                        mapOf(
                            "dynamicColorSupported" to supported,
                            "seedArgb" to seed
                        )
                    )
                }
                "clearCache" -> {
                    incomingFilesExecutor.execute {
                        val cleared = listOfNotNull(
                            cacheDir,
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) codeCacheDir else null,
                            externalCacheDir
                        ).distinctBy { it.absolutePath }.all(::deleteDirectoryContents)
                        runOnUiThread { result.success(cleared) }
                    }
                }
                "clearApplicationData" -> {
                    // Return to Dart first so the confirmation sheet can close.
                    // Android terminates this process as part of clearing data.
                    result.success(true)
                    Handler(Looper.getMainLooper()).postDelayed({
                        (getSystemService(ACTIVITY_SERVICE) as ActivityManager)
                            .clearApplicationUserData()
                    }, 220)
                }
                "compressImage" -> images.compress(call, result)
                else -> result.notImplemented()
            }
        }
    }

    /**
     * Android does not expose Monet's chosen seed directly. WallpaperColors'
     * primary color is the public wallpaper-derived source closest to that
     * seed, and unlike system_accent1_500 it is not held by an OEM theme
     * resource cache after a wallpaper change. The system accent remains a
     * safe fallback for live wallpapers or launchers that publish no colors.
     */
    private fun resolveDynamicSeedColor(): Long? {
        val wallpaperSeed = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            try {
                WallpaperManager.getInstance(this)
                    .getWallpaperColors(WallpaperManager.FLAG_SYSTEM)
                    ?.primaryColor
                    ?.toArgb()
            } catch (_: Exception) {
                null
            }
        } else {
            null
        }
        val color = wallpaperSeed ?: try {
            getColor(android.R.color.system_accent1_500)
        } catch (_: Exception) {
            return null
        }
        return color.toLong() and 0xFFFFFFFFL
    }

    private fun deleteDirectoryContents(directory: File): Boolean {
        if (!directory.exists()) return true
        return directory.listFiles()?.all { child ->
            if (child.isDirectory) child.deleteRecursively() else child.delete()
        } ?: true
    }
}
