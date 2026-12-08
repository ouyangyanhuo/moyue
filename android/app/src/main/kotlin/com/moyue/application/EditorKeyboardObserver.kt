package com.moyue.application

import android.annotation.TargetApi
import android.app.Activity
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.view.WindowInsetsAnimation
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel

/**
 * Observes a sibling of FlutterView; never replaces Flutter's insets callbacks.
 * Streams frame-synchronized IME bottom progress on Android 11+ alongside
 * boundary events, with a failsafe timer in case an OEM ROM drops `onEnd`.
 */
class EditorKeyboardObserver(
    private val activity: Activity,
    messenger: BinaryMessenger,
) : EventChannel.StreamHandler {
    private val channel = EventChannel(messenger, "com.moyue.application/editor_keyboard")
    private val mainHandler = Handler(Looper.getMainLooper())
    private var probe: View? = null
    private var settleFailsafe: Runnable? = null

    init {
        channel.setStreamHandler(this)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        detach()
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            events.error("unsupported", "IME animation events require Android 11", null)
            return
        }
        attach(events)
    }

    @TargetApi(Build.VERSION_CODES.R)
    private fun attach(events: EventChannel.EventSink) {
        val parent = activity.findViewById<ViewGroup>(android.R.id.content)
        val observer = View(activity)
        val animations = mutableSetOf<WindowInsetsAnimation>()
        var lastSettledBottom = -1
        var lastReportedBottom = -1
        var changing = false

        fun cancelFailsafe() {
            settleFailsafe?.let { mainHandler.removeCallbacks(it) }
            settleFailsafe = null
        }

        fun publishSettled(insets: WindowInsets?) {
            if (insets == null || animations.isNotEmpty()) return
            cancelFailsafe()
            val bottom = if (insets.isVisible(WindowInsets.Type.ime())) {
                insets.getInsets(WindowInsets.Type.ime()).bottom
            } else {
                0
            }
            if (changing || bottom != lastSettledBottom || bottom != lastReportedBottom) {
                changing = false
                lastSettledBottom = bottom
                lastReportedBottom = bottom
                events.success(mapOf("phase" to "settled", "bottom" to bottom))
            }
        }

        fun armFailsafe() {
            cancelFailsafe()
            val runnable = Runnable {
                if (probe !== observer) return@Runnable
                animations.clear()
                publishSettled(observer.rootWindowInsets)
            }
            settleFailsafe = runnable
            mainHandler.postDelayed(runnable, 700L)
        }

        observer.importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
        observer.isFocusable = false
        observer.setWindowInsetsAnimationCallback(object : WindowInsetsAnimation.Callback(
            WindowInsetsAnimation.Callback.DISPATCH_MODE_CONTINUE_ON_SUBTREE
        ) {
            override fun onPrepare(animation: WindowInsetsAnimation) {
                if (animation.typeMask and WindowInsets.Type.ime() == 0) return
                animations.add(animation)
                armFailsafe()
                if (!changing) {
                    changing = true
                    events.success(mapOf("phase" to "changing"))
                }
            }

            override fun onProgress(
                insets: WindowInsets,
                runningAnimations: MutableList<WindowInsetsAnimation>,
            ): WindowInsets {
                val hasIme = runningAnimations.any {
                    it.typeMask and WindowInsets.Type.ime() != 0
                }
                if (hasIme) {
                    armFailsafe()
                    val bottom = insets.getInsets(WindowInsets.Type.ime()).bottom
                    if (bottom != lastReportedBottom) {
                        lastReportedBottom = bottom
                        events.success(mapOf("phase" to "progress", "bottom" to bottom))
                    }
                }
                return insets
            }

            override fun onEnd(animation: WindowInsetsAnimation) {
                if (!animations.remove(animation)) return
                if (animations.isEmpty()) {
                    publishSettled(observer.rootWindowInsets)
                }
            }
        })
        observer.setOnApplyWindowInsetsListener { _, insets ->
            // Handles the initial state, rotation and keyboards with animations disabled.
            publishSettled(insets)
            insets
        }
        probe = observer
        parent.addView(observer, 0, ViewGroup.LayoutParams(0, 0))
        observer.requestApplyInsets()
        observer.post {
            if (probe === observer) publishSettled(observer.rootWindowInsets)
        }
    }

    override fun onCancel(arguments: Any?) = detach()

    private fun detach() {
        settleFailsafe?.let { mainHandler.removeCallbacks(it) }
        settleFailsafe = null
        probe?.let { observer ->
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                observer.setWindowInsetsAnimationCallback(null)
                observer.setOnApplyWindowInsetsListener(null)
            }
            (observer.parent as? ViewGroup)?.removeView(observer)
        }
        probe = null
    }

    fun dispose() {
        detach()
        channel.setStreamHandler(null)
    }
}
