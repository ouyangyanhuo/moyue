package com.moyue.application

import android.app.Activity
import android.app.ActivityManager
import android.app.WallpaperManager
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.ExecutorService

internal class SystemBridge(
    private val activity: Activity,
    private val incomingFilesExecutor: ExecutorService,
    private val images: ImageCompressionWorker
) {
    private var storage: MethodChannel? = null
    private var system: MethodChannel? = null

    // Access the clipboard only after an explicit user paste action.
    private fun readEditorClipboard(result: MethodChannel.Result) {
        val clipboard = activity.getSystemService(Context.CLIPBOARD_SERVICE) as android.content.ClipboardManager
        val item = clipboard.primaryClip?.takeIf { it.itemCount > 0 }?.getItemAt(0)
        val uri = item?.uri
        if (uri == null || uri.scheme != "content") {
            result.success(item?.htmlText?.let { mapOf("html" to it) })
            return
        }
        incomingFilesExecutor.execute {
            val payload = runCatching {
                val suffix = when (activity.contentResolver.getType(uri)) {
                    "image/jpeg" -> "jpg"
                    "image/png" -> "png"
                    "image/webp" -> "webp"
                    "image/gif" -> "gif"
                    else -> return@runCatching null
                }
                val data = activity.contentResolver.openInputStream(uri)?.use { input ->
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
            activity.runOnUiThread { if (!incomingFilesExecutor.isShutdown) result.success(payload) }
        }
    }

    fun unbind() {
        storage?.setMethodCallHandler(null)
        system?.setMethodCallHandler(null)
        storage = null
        system = null
    }

    fun bind(messenger: BinaryMessenger) {
        unbind()
        storage = MethodChannel(
            messenger,
            "com.moyue.application/storage"
        )
        storage?.setMethodCallHandler { call, result ->
            if (call.method == "externalFilesDir") {
                result.success(activity.getExternalFilesDir(null)?.absolutePath)
            } else {
                result.notImplemented()
            }
        }
        system = MethodChannel(
            messenger,
            "com.moyue.application/system"
        )
        system?.setMethodCallHandler { call, result ->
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
                        val restartIntent = Intent.makeRestartActivityTask(activity.componentName)
                        activity.startActivity(restartIntent)
                        @Suppress("DEPRECATION")
                        activity.overridePendingTransition(0, 0)
                        // 立即结束旧实例：两个 FlutterEngine 并存会在着色器编译
                        // 与首帧渲染上互相争抢，表现为切换墨模式时界面卡死。
                        activity.finish()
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
                            activity.cacheDir,
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) activity.codeCacheDir else null,
                            activity.externalCacheDir
                        ).distinctBy { it.absolutePath }.all(::deleteDirectoryContents)
                        activity.runOnUiThread { if (!incomingFilesExecutor.isShutdown) result.success(cleared) }
                    }
                }
                "clearApplicationData" -> {
                    // Return to Dart first so the confirmation sheet can close.
                    // Android terminates this process as part of clearing data.
                    result.success(true)
                    Handler(Looper.getMainLooper()).postDelayed({
                        (activity.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager)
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
                WallpaperManager.getInstance(activity)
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
            activity.getColor(android.R.color.system_accent1_500)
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
