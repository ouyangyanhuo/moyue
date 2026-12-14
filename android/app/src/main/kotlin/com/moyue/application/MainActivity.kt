package com.moyue.application

import android.app.WallpaperManager
import android.app.ActivityManager
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import android.view.View
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.util.UUID
import java.util.concurrent.Executors
import kotlin.math.max

class MainActivity : FlutterActivity() {
    private var editorKeyboardObserver: EditorKeyboardObserver? = null
    private var incomingFilesChannel: MethodChannel? = null
    private val pendingIncomingFiles = mutableListOf<Map<String, String>>()
    private val incomingFilesExecutor = Executors.newSingleThreadExecutor()
    private val imageCompressionExecutor = Executors.newFixedThreadPool(2)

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
        captureIncomingIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        captureIncomingIntent(intent)
    }

    override fun onResume() {
        super.onResume()
        requestHighRefreshRate()
    }

    override fun onDestroy() {
        editorKeyboardObserver?.dispose()
        incomingFilesChannel?.setMethodCallHandler(null)
        incomingFilesExecutor.shutdownNow()
        imageCompressionExecutor.shutdownNow()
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
        incomingFilesChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.moyue.application/incoming_files"
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                if (call.method == "takePendingFiles") {
                    val files = pendingIncomingFiles.toList()
                    pendingIncomingFiles.clear()
                    result.success(files)
                } else {
                    result.notImplemented()
                }
            }
        }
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
                "compressImage" -> {
                    val bytes = call.argument<ByteArray>("bytes")
                    val quality = (call.argument<Int>("quality") ?: 75).coerceIn(1, 100)
                    val maxDimension = call.argument<Int>("maxDimension") ?: 1920
                    if (bytes == null || bytes.isEmpty()) {
                        result.success(null)
                        return@setMethodCallHandler
                    }
                    imageCompressionExecutor.execute {
                        val compressed = compressImageToWebp(bytes, quality, maxDimension)
                        runOnUiThread { result.success(compressed) }
                    }
                }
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

    private fun captureIncomingIntent(intent: Intent?) {
        if (intent == null) return
        val supportedAction = intent.action == Intent.ACTION_VIEW ||
            intent.action == Intent.ACTION_SEND ||
            intent.action == Intent.ACTION_SEND_MULTIPLE
        if (!supportedAction) return

        val uris = mutableListOf<Uri>()
        intent.data?.let(uris::add)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)?.let(uris::add)
            intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
                ?.let(uris::addAll)
        } else {
            @Suppress("DEPRECATION")
            (intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM))?.let(uris::add)
            @Suppress("DEPRECATION")
            intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)?.let(uris::addAll)
        }
        intent.clipData?.let { clip ->
            for (index in 0 until clip.itemCount) {
                clip.getItemAt(index).uri?.let(uris::add)
            }
        }
        val uniqueUris = uris.distinctBy(Uri::toString)
        if (uniqueUris.isEmpty()) return
        val fallbackMimeType = intent.type
        incomingFilesExecutor.execute {
            val staged = uniqueUris.map { uri ->
                stageIncomingUri(uri, fallbackMimeType)
            }
            runOnUiThread {
                pendingIncomingFiles.addAll(staged)
                incomingFilesChannel?.invokeMethod("incomingFilesAvailable", null)
            }
        }
    }

    private fun stageIncomingUri(uri: Uri, fallbackMimeType: String?): Map<String, String> {
        val displayName = queryDisplayName(uri)
            ?: uri.lastPathSegment?.substringAfterLast('/')
            ?: "imported-file"
        var safeName = displayName
            .replace(Regex("[\\\\/:*?\"<>|\\p{Cntrl}]"), "_")
            .take(160)
            .ifBlank { "imported-file" }
        fun failure(reason: String) = mapOf("name" to safeName, "failure" to reason)
        return try {
            if (safeName.substringAfterLast('.', "").lowercase() !in SUPPORTED_EXTENSIONS) {
                val mimeExtension = extensionForMimeType(
                    contentResolver.getType(uri) ?: fallbackMimeType
                ) ?: return failure("unsupportedType")
                if (mimeExtension == "txt" && safeName.contains('.')) return failure("unsupportedType")
                safeName = if (safeName.contains('.')) {
                    "${safeName.substringBeforeLast('.')}.$mimeExtension"
                } else {
                    "$safeName.$mimeExtension"
                }
            }

            val incomingDirectory = File(cacheDir, "incoming-files").apply { mkdirs() }
            val target = File(incomingDirectory, "${UUID.randomUUID()}-$safeName")
            try {
                val input = contentResolver.openInputStream(uri)
                    ?: return failure("unreadableFile")
                input.use { stream -> FileOutputStream(target).use(stream::copyTo) }
                mapOf("name" to safeName, "path" to target.absolutePath)
            } catch (_: Exception) {
                target.delete()
                failure("unreadableFile")
            }
        } catch (_: Exception) {
            failure("unreadableFile")
        }
    }

    private fun queryDisplayName(uri: Uri): String? = try {
        contentResolver.query(
            uri,
            arrayOf(OpenableColumns.DISPLAY_NAME),
            null,
            null,
            null
        )?.use { cursor ->
            if (!cursor.moveToFirst()) return@use null
            val index = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
            if (index < 0) null else cursor.getString(index)
        }
    } catch (_: Exception) {
        null
    }

    private fun extensionForMimeType(mimeType: String?): String? = when (
        mimeType?.substringBefore(';')?.trim()?.lowercase()
    ) {
        "text/markdown", "text/x-markdown" -> "md"
        "application/epub+zip" -> "epub"
        "text/plain" -> "txt"
        "text/html", "application/xhtml+xml" -> "html"
        "application/zip", "application/x-zip-compressed" -> "zip"
        "application/x-moyue" -> "moyue"
        else -> null
    }

    private fun compressImageToWebp(
        bytes: ByteArray,
        quality: Int,
        maxDimension: Int
    ): ByteArray? {
        var decoded: Bitmap? = null
        var transformed: Bitmap? = null
        return try {
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
            val rawWidth = bounds.outWidth
            val rawHeight = bounds.outHeight
            if (rawWidth <= 0 || rawHeight <= 0) return null

            var sampleSize = 1
            if (maxDimension > 0) {
                val halfWidth = rawWidth / 2
                val halfHeight = rawHeight / 2
                while (halfWidth / sampleSize >= maxDimension &&
                    halfHeight / sampleSize >= maxDimension
                ) {
                    sampleSize *= 2
                }
            }

            val decodeOptions = BitmapFactory.Options().apply {
                inSampleSize = sampleSize
                inPreferredConfig = Bitmap.Config.ARGB_8888
            }
            decoded = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, decodeOptions)
                ?: return null

            val orientation = readExifOrientation(bytes)
            val matrix = Matrix()
            var swapsAxes = false
            when (orientation) {
                ExifInterface.ORIENTATION_ROTATE_90 -> {
                    matrix.postRotate(90f)
                    swapsAxes = true
                }
                ExifInterface.ORIENTATION_ROTATE_180 -> matrix.postRotate(180f)
                ExifInterface.ORIENTATION_ROTATE_270 -> {
                    matrix.postRotate(270f)
                    swapsAxes = true
                }
                ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> matrix.postScale(-1f, 1f)
                ExifInterface.ORIENTATION_FLIP_VERTICAL -> matrix.postScale(1f, -1f)
                ExifInterface.ORIENTATION_TRANSPOSE -> {
                    matrix.postRotate(90f)
                    matrix.postScale(-1f, 1f)
                    swapsAxes = true
                }
                ExifInterface.ORIENTATION_TRANSVERSE -> {
                    matrix.postRotate(270f)
                    matrix.postScale(-1f, 1f)
                    swapsAxes = true
                }
            }

            val orientedWidth = if (swapsAxes) decoded.height else decoded.width
            val orientedHeight = if (swapsAxes) decoded.width else decoded.height
            val longestEdge = max(orientedWidth, orientedHeight)
            if (maxDimension > 0 && longestEdge > maxDimension) {
                val scale = maxDimension.toFloat() / longestEdge.toFloat()
                matrix.postScale(scale, scale)
            }

            val outputBitmap = if (!matrix.isIdentity) {
                transformed = Bitmap.createBitmap(
                    decoded,
                    0,
                    0,
                    decoded.width,
                    decoded.height,
                    matrix,
                    true
                )
                transformed
            } else {
                decoded
            }

            val format = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                Bitmap.CompressFormat.WEBP_LOSSY
            } else {
                @Suppress("DEPRECATION")
                Bitmap.CompressFormat.WEBP
            }
            val output = ByteArrayOutputStream()
            if (!outputBitmap.compress(format, quality, output)) return null
            output.toByteArray()
        } catch (_: OutOfMemoryError) {
            null
        } catch (_: Exception) {
            null
        } finally {
            if (transformed != null && transformed !== decoded) {
                transformed.recycle()
            }
            decoded?.recycle()
        }
    }

    private fun readExifOrientation(bytes: ByteArray): Int {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) {
            return ExifInterface.ORIENTATION_NORMAL
        }
        return try {
            ExifInterface(ByteArrayInputStream(bytes)).getAttributeInt(
                ExifInterface.TAG_ORIENTATION,
                ExifInterface.ORIENTATION_NORMAL
            )
        } catch (_: Exception) {
            ExifInterface.ORIENTATION_NORMAL
        }
    }

    companion object {
        private val SUPPORTED_EXTENSIONS = setOf("md", "html", "htm", "zip", "moyue", "epub", "txt")
    }
}
