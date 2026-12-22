package com.zarz.mornye

import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.view.View
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

/** Visible, first-party YouTube embed. The caller supplies a video ID, never a
 * site, HTML, a media URL, or a JavaScript bridge. */
internal class FroggyVideoFactory : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    @SuppressLint("SetJavaScriptEnabled")
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
        val params = args as? Map<*, *>
        val id = params?.get("id") as? String ?: ""
        if (!Regex("[A-Za-z0-9_-]{11}").matches(id)) return EmptyPlayer(context)
        val auto = if (params?.get("autoplay") == true) 1 else 0
        val player = try {
            WebView(context)
        } catch (_: Exception) {
            return EmptyPlayer(context)
        }
        player.setBackgroundColor(Color.BLACK)
        player.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            allowFileAccess = false
            allowContentAccess = false
            mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
            mediaPlaybackRequiresUserGesture = auto == 0
        }
        player.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                if (!request.isForMainFrame) return false
                val uri = request.url
                if (uri.scheme == "https" && uri.host == "www.youtube.com" &&
                    uri.path == "/embed/$id") return false
                if (request.hasGesture() && uri.scheme == "https") {
                    runCatching {
                        context.startActivity(
                            Intent(Intent.ACTION_VIEW, uri).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        )
                    }
                }
                return true
            }
        }
        val referrer = "https://${context.packageName.lowercase()}/"
        player.loadUrl(
            "https://www.youtube.com/embed/$id?autoplay=$auto&playsinline=1&controls=1&fs=0",
            mapOf("Referer" to referrer),
        )
        return object : PlatformView {
            override fun getView(): View = player
            override fun dispose() {
                player.stopLoading()
                player.onPause()
                player.loadUrl("about:blank")
                player.destroy()
            }
        }
    }

    // On a device without Android System WebView the surrounding screen
    // still offers the official app link.
    private class EmptyPlayer(context: Context) : PlatformView {
        private val placeholder = android.widget.ImageView(context).apply {
            setImageResource(android.R.drawable.ic_dialog_alert)
        }
        override fun getView(): View = placeholder
        override fun dispose() = Unit
    }
}
