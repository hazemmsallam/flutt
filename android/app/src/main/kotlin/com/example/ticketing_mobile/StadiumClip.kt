package com.example.ticketing_mobile

import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import java.net.URI

/** Only the host can set the media source. WebView requests use a fixed virtual path. */
internal class StadiumClip(private val base: String?) {
    @Volatile private var clip: URI? = null

    fun setSource(raw: String) {
        // This path is provided by the app, not JavaScript.
        clip = runCatching {
            if (base != null && raw.matches(Regex("/uploads/stadium-[0-9a-f]{32}[.]mp4"))) URI(base + raw)
            else URI(raw).takeIf { raw.length <= 2048 && it.scheme == "https" &&
                it.host != null && it.userInfo == null && it.fragment == null &&
                it.path.endsWith(".mp4", true) }
        }.getOrNull()
    }

    // A single virtual media endpoint. No cookies, bearer headers, or redirects.
    fun stream(request: WebResourceRequest): WebResourceResponse? {
        val uri = clip ?: return null
        val http = runCatching { uri.toURL().openConnection() as java.net.HttpURLConnection }
            .getOrNull() ?: return null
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
            null
        }
    }
}
