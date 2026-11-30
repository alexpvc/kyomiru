package com.animeapp.anime_app

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapRegionDecoder
import android.graphics.Rect
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/**
 * Cuts very tall manga pages (long strips) into pieces a screen can show at
 * full sharpness. See lib/reader/page_store.dart.
 */
class PageCutter : MethodChannel.MethodCallHandler {
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "cut") return result.notImplemented()
        val path = call.argument<String>("path")!!
        val height = call.argument<Int>("height")!!
        worker.execute {
            val out = runCatching { cut(path, height) }
            main.post {
                out.onSuccess { result.success(it) }
                    .onFailure { result.error("cut", it.message, null) }
            }
        }
    }

    /** Writes "<path>.0", "<path>.1"... and returns each one's height. */
    private fun cut(path: String, step: Int): List<Int> {
        val decoder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            BitmapRegionDecoder.newInstance(path)
        } else {
            @Suppress("DEPRECATION")
            BitmapRegionDecoder.newInstance(path, false)
        } ?: error("This picture can't be cut")
        try {
            val heights = mutableListOf<Int>()
            var top = 0
            while (top < decoder.height) {
                // The last piece takes a short rest along.
                val rest = decoder.height - top
                val h = if (rest < step * 3 / 2) rest else step
                val options = BitmapFactory.Options()
                val piece = decoder.decodeRegion(Rect(0, top, decoder.width, top + h), options)
                    ?: error("This picture can't be cut")
                val temp = File("$path.${heights.size}.new")
                temp.outputStream().use { piece.compress(Bitmap.CompressFormat.JPEG, 92, it) }
                piece.recycle()
                temp.renameTo(File("$path.${heights.size}"))
                heights.add(h)
                top += h
            }
            return heights
        } finally {
            decoder.recycle()
        }
    }
}
