package com.moyue.application

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors
import kotlin.math.max

internal class ImageCompressionWorker {
    private val executor = Executors.newFixedThreadPool(2)
    private val main = Handler(Looper.getMainLooper())

    fun compress(call: MethodCall, result: MethodChannel.Result) {
        val bytes = call.argument<ByteArray>("bytes")
        if (bytes == null || bytes.isEmpty()) {
            result.success(null)
            return
        }
        val quality = (call.argument<Int>("quality") ?: 75).coerceIn(1, 100)
        val maxDimension = call.argument<Int>("maxDimension") ?: 1920
        executor.execute {
            val compressed = compressImageToWebp(bytes, quality, maxDimension)
            main.post { if (!executor.isShutdown) result.success(compressed) }
        }
    }

    fun dispose() {
        executor.shutdownNow()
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
}
