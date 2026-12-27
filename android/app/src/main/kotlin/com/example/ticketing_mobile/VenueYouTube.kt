package com.example.ticketing_mobile

import android.annotation.SuppressLint
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Color
import android.net.Uri
import android.view.View
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

/** Register once per engine. The platform view accepts a video ID, never arbitrary HTML. */
class VenueYouTube(engine: FlutterEngine, private val app: Context) :
    PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    private val channel = MethodChannel(engine.dartExecutor.binaryMessenger, "ticketing/youtube")
    private val players = mutableSetOf<Player>()
    private val registered = engine.platformViewsController.registry
        .registerViewFactory("ticketing-youtube", this)

    private fun videoId(args: Any?): String? =
        ((args as? Map<*, *>)?.get("videoId") as? String)
            ?.takeIf { it.matches(Regex("[a-zA-Z0-9_-]{11}")) }

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "isSupported" -> result.success(registered)
                "openExternal" -> {
                    val id = videoId(call.arguments)
                    if (id == null) result.error("invalid_id", "Invalid YouTube video.", null)
                    else if (open(Uri.parse("https://www.youtube.com/watch?v=$id"))) result.success(null)
                    else result.error("unavailable", "No video app or browser is available.", null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun open(uri: Uri): Boolean = try {
        app.startActivity(Intent(Intent.ACTION_VIEW, uri).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        true
    } catch (_: ActivityNotFoundException) {
        false
    } catch (_: SecurityException) {
        false
    }

    override fun create(context: Context, viewId: Int, args: Any?): PlatformView =
        Player(context, videoId(args), (args as? Map<*, *>)?.get("stadiumScreen") == true).also { players.add(it) }

    fun pause() = players.forEach { it.pause() }
    fun resume() = players.forEach { it.browser?.onResume() }
    fun close() {
        channel.setMethodCallHandler(null)
        players.toList().forEach { it.dispose() }
    }

    @SuppressLint("SetJavaScriptEnabled")
    private inner class Player(context: Context, id: String?, stadiumScreen: Boolean) : PlatformView {
        private val frame = FrameLayout(context).apply { setBackgroundColor(Color.BLACK) }
        var browser: WebView? = null
            private set

        init {
            if (id != null) {
                // The Android application ID identifies this embed to YouTube via Referer.

                val options = if (stadiumScreen) {
                    "&amp;loop=1&amp;playlist=$id&amp;controls=0&amp;disablekb=1&amp;fs=0"
                } else ""
                val origin = "https://${app.packageName.lowercase()}"
                val web = WebView(context)
                browser = web
                if (stadiumScreen) {
                    web.isFocusable = false
                    web.isFocusableInTouchMode = false
                    web.importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
                }
                frame.addView(web)
                web.setBackgroundColor(Color.BLACK)
                // Do not flash Android's default video icon before YouTube's first frame.
                web.webChromeClient = object : WebChromeClient() {
                    override fun getDefaultVideoPoster(): Bitmap =
                        Bitmap.createBitmap(1, 1, Bitmap.Config.ARGB_8888)
                }
                with(web.settings) {
                    javaScriptEnabled = true
                    domStorageEnabled = true
                    allowFileAccess = false
                    allowContentAccess = false
                    mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
                    // Boards autoplay. A gallery tap also happens before WebView creation.
                    mediaPlaybackRequiresUserGesture = false
                }
                web.webViewClient = object : WebViewClient() {
                    override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                        val uri = request.url
                        if (uri.scheme != "https") return true
                        if (!request.isForMainFrame) return false
                        // Keep the local player document pinned. A user-tapped YouTube
                        // link can leave the app, but redirects cannot open another app.
                        if (!stadiumScreen && request.hasGesture() && uri.host in setOf("www.youtube.com", "m.youtube.com", "youtube.com")) {
                            open(uri)
                        }
                        return true
                    }
                }
                val html = """
                    <!doctype html><html><head>
                    <meta name="viewport" content="width=device-width,initial-scale=1">
                    <meta name="referrer" content="strict-origin-when-cross-origin">
                    <style>
                      html,body,iframe{margin:0;border:0;width:100%;height:100%;display:block}
                      body{background:#111}
                      body::before{content:"";position:absolute;inset:0;margin:auto;width:26px;height:26px;
                        border:3px solid #ffffff40;border-top-color:#f58229;border-radius:50%;
                        animation:spin .9s linear infinite;z-index:-1}
                      body.loaded::before{display:none}
                      @keyframes spin{to{transform:rotate(360deg)}}
                    </style>
                    </head><body>
                    <iframe id="player" title="YouTube" onload="document.body.className='loaded'"
                      allow="autoplay; encrypted-media; picture-in-picture"
                      src="https://www.youtube.com/embed/$id?autoplay=1$options&amp;playsinline=1&amp;enablejsapi=1&amp;origin=$origin"></iframe>
                    </body></html>
                """.trimIndent()
                web.loadDataWithBaseURL("$origin/", html, "text/html", "utf-8", null)
            }
        }

        fun pause() {
            browser?.evaluateJavascript(
                """document.getElementById('player')?.contentWindow.postMessage('{"event":"command","func":"pauseVideo","args":[]}', 'https://www.youtube.com')""", null
            )
            browser?.onPause()
        }

        override fun getView(): View = frame
        override fun dispose() {
            players.remove(this)
            browser?.let { view ->
                frame.removeView(view)
                view.stopLoading()
                view.destroy()
            }
            browser = null
        }
    }
}
