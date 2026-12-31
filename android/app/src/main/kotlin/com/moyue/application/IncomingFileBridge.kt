package com.moyue.application

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.OpenableColumns
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.UUID
import java.util.concurrent.ExecutorService

internal class IncomingFileBridge(
    private val activity: Activity,
    private val incomingFilesExecutor: ExecutorService
) {
    private var incomingFilesChannel: MethodChannel? = null
    private val pendingIncomingFiles = mutableListOf<Map<String, String>>()

    fun bind(messenger: BinaryMessenger) {
        unbind()
        incomingFilesChannel = MethodChannel(
            messenger,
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
    }

    fun unbind() {
        incomingFilesChannel?.setMethodCallHandler(null)
        incomingFilesChannel = null
    }

    fun capture(intent: Intent?) {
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
            activity.runOnUiThread {
                if (incomingFilesExecutor.isShutdown) return@runOnUiThread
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
                    activity.contentResolver.getType(uri) ?: fallbackMimeType
                ) ?: return failure("unsupportedType")
                if (mimeExtension == "txt" && safeName.contains('.')) return failure("unsupportedType")
                safeName = if (safeName.contains('.')) {
                    "${safeName.substringBeforeLast('.')}.$mimeExtension"
                } else {
                    "$safeName.$mimeExtension"
                }
            }

            val incomingDirectory = File(activity.cacheDir, "incoming-files").apply { mkdirs() }
            val target = File(incomingDirectory, "${UUID.randomUUID()}-$safeName")
            try {
                val input = activity.contentResolver.openInputStream(uri)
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
        activity.contentResolver.query(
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

    companion object {
        private val SUPPORTED_EXTENSIONS = setOf("md", "html", "htm", "zip", "moyue", "epub", "txt")
    }
}
