package com.example.ticketing_mobile

import android.annotation.SuppressLint
import android.content.Context
import android.view.View
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import java.io.ByteArrayInputStream

class VenueTourFactory : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView =
        VenueTour(context, args as String)
}

// Local scene only. There is no JS interface, external navigation or access to device files.
@SuppressLint("SetJavaScriptEnabled")
private class VenueTour(context: Context, layout: String) : PlatformView {
    private val origin = "https://venue.invalid/"
    private val browser = WebView(context).apply {
        settings.javaScriptEnabled = true
        settings.allowFileAccess = false
        settings.allowContentAccess = false
        settings.domStorageEnabled = false
        setBackgroundColor(0xff211a19.toInt())
        webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest) = true
            override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse {
                val url = request.url.toString()
                val path = url.removePrefix(origin)
                fun denied() = WebResourceResponse("text/plain", "utf-8", 404, "Not found", emptyMap(), null)
                if (path == url || !Regex("[a-zA-Z0-9./_-]+").matches(path) || ".." in path) return denied()
                val mime = when (path.substringAfterLast('.')) {
                    "html" -> "text/html"
                    "js" -> "application/javascript"
                    "png" -> "image/png"
                    "json" -> "application/json"
                    else -> return denied()
                }
                val stream = try {
                    when (path) {
                        "layout.json" -> ByteArrayInputStream(layout.toByteArray())
                        "venue/chair.png", "venue/back.png", "venue/linen.png" ->
                            context.assets.open("flutter_assets/assets/" + path)
                        else -> context.assets.open("venue-tour/" + path)
                    }
                } catch (_: java.io.IOException) { return denied() }
                return WebResourceResponse(mime, "utf-8", 200, "OK", mapOf("Cache-Control" to "no-store"), stream)
            }
        }
        loadUrl(origin + "tour.html")
    }

    override fun getView(): View = browser
    override fun dispose() {
        browser.stopLoading()
        browser.destroy()
    }
}
