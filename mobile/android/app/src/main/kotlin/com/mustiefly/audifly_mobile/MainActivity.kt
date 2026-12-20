package com.mustiefly.audifly_mobile

import android.app.Activity
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Bundle
import android.util.Base64
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import kotlin.math.min

class MainActivity : AudioServiceActivity() {
    private val shareChannelName = "com.mustiefly.audifly/share"
    private var shareChannel: MethodChannel? = null
    private var pendingSharedText: String? = null
    private var pendingWidgetAction: String? = null
    private var pendingPhotoResult: MethodChannel.Result? = null
    private val reqPickAvatar = 4107

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        extractSharedText(intent)?.let { pendingSharedText = it }
        intent?.getStringExtra(AudiflyWidgetProvider.EXTRA_WIDGET_ACTION)
            ?.takeIf { it.isNotEmpty() }
            ?.let { pendingWidgetAction = it }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        shareChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, shareChannelName)
        shareChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "getInitialSharedText" -> {
                    val text = pendingSharedText
                    pendingSharedText = null
                    pendingWidgetAction?.let { act ->
                        pendingWidgetAction = null
                        shareChannel?.invokeMethod("onWidgetAction", act)
                    }
                    result.success(text)
                }
                "openUrl" -> {
                    val url = call.arguments as? String
                    if (url != null && (url.startsWith("https://") || url.startsWith("http://"))) {
                        try {
                            val browserIntent = Intent(Intent.ACTION_VIEW, Uri.parse(url))
                            startActivity(browserIntent)
                            result.success(true)
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    } else {
                        result.success(false)
                    }
                }
                "pickAvatarPhoto" -> {
                    if (pendingPhotoResult != null) {
                        result.success(null)
                    } else {
                        try {
                            pendingPhotoResult = result
                            val pickIntent = Intent(Intent.ACTION_GET_CONTENT).apply {
                                type = "image/*"
                                addCategory(Intent.CATEGORY_OPENABLE)
                            }
                            @Suppress("DEPRECATION")
                            startActivityForResult(pickIntent, reqPickAvatar)
                        } catch (e: Exception) {
                            pendingPhotoResult = null
                            result.success(null)
                        }
                    }
                }
                "updateWidget" -> {
                    val args = call.arguments as? Map<*, *>
                    if (args != null) {
                        val title = (args["title"] as? String) ?: "Audifly"
                        val artist = (args["artist"] as? String) ?: "Müzik Özgürlüktür"
                        val playing = (args["playing"] as? Boolean) ?: false
                        AudiflyWidgetProvider.updateAllWidgets(applicationContext, title, artist, playing)
                    }
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val widgetAction = intent.getStringExtra(AudiflyWidgetProvider.EXTRA_WIDGET_ACTION)
        if (!widgetAction.isNullOrEmpty()) {
            shareChannel?.invokeMethod("onWidgetAction", widgetAction)
        }
        extractSharedText(intent)?.let { text ->
            val ch = shareChannel
            if (ch != null) {
                ch.invokeMethod("onSharedText", text)
            } else {
                pendingSharedText = text
            }
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == reqPickAvatar) {
            val cb = pendingPhotoResult
            pendingPhotoResult = null
            if (cb == null) return
            val uri = if (resultCode == Activity.RESULT_OK) data?.data else null
            if (uri == null) {
                cb.success(null)
                return
            }
            cb.success(encodeAvatarUri(uri))
        }
    }

    private fun encodeAvatarUri(uri: Uri): String? {
        return try {
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            contentResolver.openInputStream(uri)?.use {
                BitmapFactory.decodeStream(it, null, bounds)
            }
            var sampleSize = 1
            if (bounds.outWidth > 0 && bounds.outHeight > 0) {
                while ((bounds.outWidth / sampleSize) > 512 && (bounds.outHeight / sampleSize) > 512) {
                    sampleSize *= 2
                }
            }
            val decodeOpts = BitmapFactory.Options().apply { inSampleSize = sampleSize }
            val rawBitmap = contentResolver.openInputStream(uri)?.use {
                BitmapFactory.decodeStream(it, null, decodeOpts)
            } ?: return null

            val side = min(rawBitmap.width, rawBitmap.height)
            val left = (rawBitmap.width - side) / 2
            val top = (rawBitmap.height - side) / 2
            val cropped = Bitmap.createBitmap(rawBitmap, left, top, side, side)
            val scaled = Bitmap.createScaledBitmap(cropped, 128, 128, true)
            var quality = 75
            var dataUri = ""
            while (quality >= 40) {
                val out = ByteArrayOutputStream()
                scaled.compress(Bitmap.CompressFormat.JPEG, quality, out)
                val b64 = Base64.encodeToString(out.toByteArray(), Base64.NO_WRAP)
                dataUri = "data:image/jpeg;base64,$b64"
                if (dataUri.length <= 34500) break
                quality -= 15
            }
            if (cropped != rawBitmap) cropped.recycle()
            if (scaled != cropped) scaled.recycle()
            rawBitmap.recycle()
            if (dataUri.length <= 35000) dataUri else null
        } catch (e: Exception) {
            null
        }
    }

    private fun extractSharedText(intent: Intent?): String? {
        if (intent == null) return null
        if (intent.action == Intent.ACTION_SEND && intent.type == "text/plain") {
            return intent.getStringExtra(Intent.EXTRA_TEXT)?.trim()?.takeIf { it.isNotEmpty() }
        }
        return null
    }
}
