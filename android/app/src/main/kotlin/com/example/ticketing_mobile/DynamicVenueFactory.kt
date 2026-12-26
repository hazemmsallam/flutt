package com.example.ticketing_mobile

import android.annotation.SuppressLint
import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.view.View
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebMessage
import android.webkit.WebMessagePort
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import org.json.JSONObject
import java.io.ByteArrayInputStream
import java.net.URI
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

class DynamicVenueFactory(private val messenger: BinaryMessenger) :
    PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView =
        DynamicVenue(context, messenger, viewId, args as? Map<*, *>)
}

private const val ORIGIN = "https://viewer.invalid"
private val ENTRY = Regex("/viewer/v[1-9][0-9]*/index\\.html")
private val ASSET = Regex("[a-zA-Z0-9_.-]+(?:/[a-zA-Z0-9_.-]+)*")
private const val MAX_FILE = 4 * 1024 * 1024
private const val MAX_TOTAL = 24 * 1024 * 1024

private fun trustedOrigin(raw: String?): String? {
    val uri = runCatching { URI(raw ?: return null) }.getOrNull() ?: return null
    if (uri.host == null || uri.rawUserInfo != null || uri.rawQuery != null ||
        uri.rawFragment != null || uri.rawPath !in listOf("", "/") ||
        uri.port == 0 || uri.port > 65535) return null
    if (uri.scheme != "https" &&
        !(uri.scheme == "http" && uri.host in listOf("127.0.0.1", "localhost"))) return null
    return "${uri.scheme}://${uri.rawAuthority}"
}

// The page can identify a table, seat or admission section.
// Quantities, reservations and payments stay on the Flutter side.
private fun validatedMessage(raw: String): String? {
    if (raw.length !in 1..256) return null
    val json = runCatching { JSONObject(raw) }.getOrNull() ?: return null
    return when (val type = json.opt("type")) {
        "ready" -> if (json.length() == 2 && json.opt("version") == 1)
            """{"type":"ready","version":1}""" else null
        "toggleSeat", "chooseAdmission", "toggleTable" -> {
            val field = when (type) {
                "toggleSeat" -> "seatId"
                "toggleTable" -> "tableId"
                else -> "sectionId"
            }
            val id = json.opt(field)
            if (json.length() != 2 || (id !is Int && id !is Long) ||
                (id as Number).toLong() !in 1..9007199254740991L) return null
            """{"type":"$type","$field":$id}"""
        }
        "stadiumFrame" -> {
            val frame = json.optJSONArray("values") ?: return null
            if (json.length() != 2 || frame.length() !in listOf(0, 8)) return null
            for (i in 0 until frame.length()) {
                val n = frame.opt(i)
                if (n !is Int || n !in -800000..800000) return null
            }
            """{"type":"stadiumFrame","values":$frame}"""
        }
        "playStadiumVideo" -> if (json.length() == 1) """{"type":"playStadiumVideo"}""" else null
        "rendered" -> if (json.length() == 1) """{"type":"rendered"}""" else null
        // An explicit JS error or a malformed message both trigger fallback.
        else -> null
    }
}

@SuppressLint("SetJavaScriptEnabled")
private class DynamicVenue(
    context: Context, messenger: BinaryMessenger, viewId: Int, params: Map<*, *>?
) : PlatformView {
    private val channel = MethodChannel(messenger, "dynamic-venue/$viewId")
    private val root = FrameLayout(context)
    private val ui = Handler(Looper.getMainLooper())
    private val base = trustedOrigin(params?.get("baseUrl") as? String)
    private val entry = (params?.get("viewerUrl") as? String)?.takeIf(ENTRY::matches)
    private val directory = entry?.removeSuffix("index.html")
    private var browser: WebView? = null
    private var port: WebMessagePort? = null
    @Volatile private var clip: URI? = null
    private var started = false
    @Volatile private var closed = false

    // Share texture bytes between redraws, never between separate viewer sessions.
    private val cache = mutableMapOf<String, ByteArray>()
    private var cachedBytes = 0

    init {
        channel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "start" -> {
                        if (!started) {
                            started = true
                            start(context)
                        }
                    }
                    "stadiumSource" -> {
                        // This path is provided by the app, not JavaScript.
                        val raw = call.arguments as? String ?: ""
                        clip = runCatching {
                            if (raw.matches(Regex("/uploads/stadium-[0-9a-f]{32}[.]mp4"))) URI(base + raw)
                            else URI(raw).takeIf { raw.length <= 2048 && it.scheme == "https" &&
                                it.host != null && it.userInfo == null && it.fragment == null &&
                                it.path.endsWith(".mp4", true) }
                        }.getOrNull()
                    }
                    "send" -> {
                        val data = call.arguments as? String
                        check(data != null && data.length in 1..MAX_FILE)
                        checkNotNull(port).postMessage(WebMessage(data))
                    }
                    else -> return@setMethodCallHandler result.notImplemented()
                }
            } catch (_: Exception) {
                fail()
                return@setMethodCallHandler result.error("unavailable", "Viewer unavailable", null)
            }
            result.success(null)
        }
    }

    private fun start(context: Context) {
        check(!closed && base != null && entry != null)
        val view = WebView(context)
        browser = view
        view.settings.apply {
            javaScriptEnabled = true
            allowFileAccess = false
            allowContentAccess = false
            domStorageEnabled = false
            javaScriptCanOpenWindowsAutomatically = false
            setGeolocationEnabled(false)
            mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
            cacheMode = WebSettings.LOAD_NO_CACHE
        }
        view.setBackgroundColor(0xff151421.toInt())
        view.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest) = true

            override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse {
                val url = request.url.toString()
                if (closed || request.method != "GET" || directory == null ||
                    !url.startsWith(ORIGIN + directory)) return denied()
                val path = url.removePrefix(ORIGIN)
                if (request.isForMainFrame && path != entry) return denied()
                if (!request.isForMainFrame && path == "/viewer/v1/stadium.mp4") {
                    return streamClip(request)
                }
                val file = path.removePrefix(directory)
                if (file.length > 200 || !ASSET.matches(file) || ".." in file ||
                    file.split('/').any { it.startsWith('.') }) return denied()
                val mime = when (file.substringAfterLast('.')) {
                    "html" -> if (path == entry && request.isForMainFrame) "text/html" else return denied()
                    "js", "mjs" -> "application/javascript"
                    "css" -> "text/css"
                    "png" -> "image/png"
                    "jpg", "jpeg" -> "image/jpeg"
                    "webp" -> "image/webp"
                    "json" -> "application/json"
                    else -> return denied()
                }
                return try {
                    val bytes = asset(path)
                    WebResourceResponse(mime, if (mime.startsWith("image/")) null else "utf-8",
                        200, "OK", HEADERS, ByteArrayInputStream(bytes))
                } catch (_: Exception) {
                    ui.post { fail() }
                    denied()
                }
            }

            override fun onPageFinished(view: WebView, url: String) {
                if (closed || port != null) return
                if (url != ORIGIN + entry || view.url != url) return fail()
                try {
                    val pair = view.createWebMessageChannel()
                    port = pair[0]
                    pair[0].setWebMessageCallback(object : WebMessagePort.WebMessageCallback() {
                        override fun onMessage(port: WebMessagePort, message: WebMessage) {
                            if (closed) return
                            val payload = validatedMessage(message.data ?: "") ?: return fail()
                            channel.invokeMethod("message", payload)
                        }
                    })
                    view.postWebMessage(WebMessage("venue-port-v1", arrayOf(pair[1])), Uri.parse(ORIGIN))
                } catch (_: Exception) {
                    fail()
                }
            }

            override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
                if (request.isForMainFrame) fail()
            }

            override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
                fail()
                return true
            }
        }
        root.addView(view)
        view.loadUrl(ORIGIN + entry)
    }

    // Only the WebView interception worker can wait. Dart owns network access
    // and receives a validated relative path, never headers or credentials.
    private fun asset(path: String): ByteArray {
        check(Looper.myLooper() != Looper.getMainLooper() && !closed)
        synchronized(cache) { cache[path]?.let { return it } }
        val done = CountDownLatch(1)
        var result: ByteArray? = null
        ui.post {
            if (closed) {
                done.countDown()
                return@post
            }
            try {
                channel.invokeMethod("asset", path, object : MethodChannel.Result {
                    override fun success(value: Any?) {
                        result = value as? ByteArray
                        done.countDown()
                    }
                    override fun error(code: String, message: String?, details: Any?) = done.countDown()
                    override fun notImplemented() = done.countDown()
                })
            } catch (_: Exception) {
                done.countDown()
            }
        }
        check(done.await(15, TimeUnit.SECONDS))
        val bytes = checkNotNull(result)
        check(bytes.size in 1..MAX_FILE)
        synchronized(cache) {
            cache[path]?.let { return it }
            check(!closed && cache.size < 64 && cachedBytes + bytes.size <= MAX_TOTAL)
            cachedBytes += bytes.size
            cache[path] = bytes
            return bytes
        }
    }

    // A single virtual media endpoint. No cookies, bearer headers, or redirects.
    private fun streamClip(request: WebResourceRequest): WebResourceResponse {
        val uri = clip ?: return denied()
        val http = runCatching { uri.toURL().openConnection() as java.net.HttpURLConnection }
            .getOrNull() ?: return denied()
        return try {
            http.instanceFollowRedirects = false
            http.connectTimeout = 8000
            http.readTimeout = 15000
            http.useCaches = false
            request.requestHeaders.entries.firstOrNull { it.key.equals("range", true) }
                ?.value?.takeIf { it.matches(Regex("bytes=[0-9]+-[0-9]*")) }
                ?.let { http.setRequestProperty("Range", it) }
            val status = http.responseCode
            check(status in listOf(200, 206) && http.contentType?.substringBefore(";") == "video/mp4")
            val headers = mutableMapOf("Cache-Control" to "no-store")
            for (name in listOf("Content-Length", "Accept-Ranges", "Content-Range")) {
                http.getHeaderField(name)?.let { headers[name] = it }
            }
            val data = object : java.io.FilterInputStream(http.inputStream) {
                override fun close() {
                    try { super.close() } finally { http.disconnect() }
                }
            }
            WebResourceResponse("video/mp4", null, status, if (status == 206) "Partial Content" else "OK", headers, data)
        } catch (_: Exception) {
            http.disconnect()
            denied()
        }
    }

    private fun denied() = WebResourceResponse("text/plain", "utf-8", 403, "Forbidden", emptyMap(), null)

    private fun fail() {
        if (closed) return
        close()
        channel.invokeMethod("message", """{"type":"error"}""")
    }

    private fun close() {
        if (closed) return
        closed = true
        runCatching { port?.close() }
        port = null
        browser?.let {
            root.removeView(it)
            it.destroy()
        }
        browser = null
        synchronized(cache) { cache.clear() }
    }

    override fun getView(): View = root

    override fun dispose() {
        channel.setMethodCallHandler(null)
        close()
    }

    companion object {
        private val HEADERS = mapOf(
            "Cache-Control" to "no-store",
            "X-Content-Type-Options" to "nosniff",
            "Referrer-Policy" to "no-referrer",
            "Content-Security-Policy" to ("default-src 'none'; base-uri 'none'; frame-ancestors 'none'; " +
                "form-action 'none'; script-src 'self'; style-src 'self' 'unsafe-inline'; " +
                "media-src 'self'; img-src 'self' blob: data:; connect-src 'self'; worker-src 'none'")
        )
    }
}
