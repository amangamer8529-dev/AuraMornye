package com.zarz.mornye

import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.net.Uri
import android.view.View
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

/** The official visible player is separate from the audio downloader.
 * The factory outlives the activity and never holds a reference to it.
 */
internal class FroggyRecordingFactory : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
        val id = args as? String
        require(id != null && Regex("[A-Za-z0-9_-]{11}").matches(id))
        return FroggyRecordingView(context, id)
    }
}

@SuppressLint("SetJavaScriptEnabled")
private class FroggyRecordingView(context: Context, id: String) : PlatformView {
    private var disposed = false
    private val player = object : WebView(context) {
        override fun onWindowVisibilityChanged(visibility: Int) {
            super.onWindowVisibilityChanged(visibility)
            if (disposed) return
            if (visibility == View.VISIBLE) {
                onResume()
            } else {
                evaluateJavascript("if(window.froggyPlayer?.pauseVideo) window.froggyPlayer.pauseVideo()", null)
                onPause()
            }
        }
    }

    init {
        val origin = "https://" + context.packageName.lowercase()
        player.setBackgroundColor(Color.BLACK)
        with(player.settings) {
            javaScriptEnabled = true
            domStorageEnabled = true
            allowFileAccess = false
            allowContentAccess = false
            mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
            // This view is only created in response to tapping a song.
            mediaPlaybackRequiresUserGesture = false
        }
        player.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                if (!request.isForMainFrame) return false
                val uri: Uri = request.url
                if (request.hasGesture() && uri.scheme == "https" && uri.userInfo == null) {
                    runCatching {
                        context.startActivity(Intent(Intent.ACTION_VIEW, uri).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    }
                }
                return true
            }
        }
        // Identify the embedding Android app using its real package name.
        // No JavaScript bridge, media extraction or hidden playback.
        val html = """
            <!doctype html><html><head>
            <meta name="viewport" content="width=device-width,initial-scale=1">
            <meta name="referrer" content="strict-origin-when-cross-origin">
            <style>html,body,#player{margin:0;width:100%;height:100%;background:black;border:0;overflow:hidden}</style>
            </head><body>
            <iframe id="player" title="YouTube"
              src="https://www.youtube.com/embed/$id?enablejsapi=1&amp;origin=$origin&amp;autoplay=1&amp;playsinline=1&amp;controls=1&amp;rel=0"
              allow="autoplay; encrypted-media; picture-in-picture" allowfullscreen></iframe>
            <script>
              function onYouTubeIframeAPIReady(){window.froggyPlayer=new YT.Player('player');}
              document.addEventListener('visibilitychange',function(){
                if(document.hidden && window.froggyPlayer?.pauseVideo) window.froggyPlayer.pauseVideo();
              });
            </script>
            <script src="https://www.youtube.com/iframe_api"></script>
            </body></html>
        """.trimIndent()
        player.loadDataWithBaseURL("$origin/", html, "text/html", "UTF-8", null)
    }

    override fun getView(): View = player

    override fun dispose() {
        disposed = true
        player.stopLoading()
        player.loadUrl("about:blank")
        player.destroy()
    }
}
