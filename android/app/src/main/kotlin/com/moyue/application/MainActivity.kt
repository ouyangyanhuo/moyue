package com.moyue.application

import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.view.View
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private var editorKeyboardObserver: EditorKeyboardObserver? = null
    private val incomingFilesExecutor = Executors.newSingleThreadExecutor()
    private val incoming = IncomingFileBridge(this, incomingFilesExecutor)
    private val images = ImageCompressionWorker()
    private val systemBridge = SystemBridge(this, incomingFilesExecutor, images)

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
        systemBridge.unbind()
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
        systemBridge.bind(flutterEngine.dartExecutor.binaryMessenger)
    }
}
