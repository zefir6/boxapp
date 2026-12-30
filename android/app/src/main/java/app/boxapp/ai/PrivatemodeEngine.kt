package app.boxapp.ai

import android.annotation.SuppressLint
import android.content.Context
import android.net.Uri
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.webkit.JavaScriptReplyProxy
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import app.boxapp.core.AppError
import app.boxapp.core.HttpError
import app.boxapp.core.LenientJson
import app.boxapp.core.clipped
import java.io.ByteArrayInputStream
import java.io.IOException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.Serializable

/**
 * Runs Privatemode's own JavaScript/WebAssembly SDK in an invisible web view.
 *
 * The SDK checks the attestation of Privatemode's servers and encrypts requests on this device, so no proxy is needed. If
 * verification fails nothing is sent; there is deliberately no fallback to an unverified connection.
 */
class PrivatemodeEngine(private val context: Context) : PrivatemodeConnection {
    /** Verifies the deployment and the key without sending any content. */
    override suspend fun verify(apiKey: String) { run(apiKey, null) }

    /** Sends an encrypted chat completion request, verifying the deployment first if that has not happened yet. */
    override suspend fun chatCompletion(apiKey: String, body: String) = run(apiKey, body).encodeToByteArray()

    @Serializable private class Call(val id: Int, val key: String, val body: String?)
    @Serializable private class Reply(
        val id: Int? = null,
        val started: Boolean? = null,
        val result: String? = null,
        val error: String? = null,
        val status: Int? = null,
        val network: Boolean? = null,
        val verifying: Boolean? = null,
    )

    /** A loaded web page and the calls waiting for its answer. Used on the main thread only. */
    private class Page(val view: WebView) {
        val started = CompletableDeferred<JavaScriptReplyProxy>()
        val calls = HashMap<Int, CompletableDeferred<Reply>>()

        fun fail(error: Exception) {
            started.completeExceptionally(error)
            calls.values.forEach { it.completeExceptionally(error) }
        }
    }

    private var page: Page? = null
    private var lastID = 0

    private suspend fun run(apiKey: String, body: String?): String = withContext(Dispatchers.Main.immediate) {
        val page = page ?: load().also { page = it }
        val id = ++lastID
        val answer = CompletableDeferred<Reply>()
        page.calls[id] = answer
        val reply = try {
            withTimeout(TIMEOUT) {
                page.started.await().postMessage(LenientJson.encodeToString(Call(id, apiKey, body)))
                answer.await()
            }
        } catch (_: TimeoutCancellationException) {
            // The page hung. Start afresh and let the caller try again later.
            discard(page, IOException("Privatemode did not answer"))
            throw IOException("Privatemode did not answer")
        } finally { page.calls.remove(id) }

        reply.result?.let { return@withContext it }
        val message = reply.error ?: "Unknown error"
        throw when {
            reply.status != null -> HttpError(reply.status, message)
            reply.network == true -> IOException(message)
            reply.verifying == true -> AppError("Privatemode could not be verified, so nothing was sent. $message".clipped(400))
            else -> AppError(message.clipped(400))
        }
    }

    @SuppressLint("SetJavaScriptEnabled", "RequiresFeature")
    private fun load(): Page {
        if (!WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER)) {
            throw AppError("Privatemode needs a newer Android System WebView. Update it in the Play Store.")
        }
        val view = WebView(context)
        val page = Page(view)
        view.settings.javaScriptEnabled = true
        view.settings.allowFileAccess = false
        view.webViewClient = object : WebViewClient() {
            override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest) = serve(request.url)
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest) = true
            override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
                discard(page, IOException("Privatemode was interrupted"))
                return true
            }
        }
        WebViewCompat.addWebMessageListener(view, "boxapp", setOf(ORIGIN)) { _, message, _, _, proxy ->
            val reply = LenientJson.decodeFromString<Reply>(message.data ?: "{}")
            when {
                reply.started == true -> page.started.complete(proxy)
                reply.started == false -> discard(page, AppError("The Privatemode component could not start"))
                else -> page.calls[reply.id]?.complete(reply)
            }
        }
        view.loadUrl("$ORIGIN/index.html")
        return page
    }

    private fun discard(page: Page, error: Exception) {
        if (this.page === page) this.page = null
        page.fail(error)
        page.view.destroy()
    }

    /** Answers requests to the made-up origin from the app's assets; everything else goes to the network. */
    private fun serve(url: Uri): WebResourceResponse? {
        if (url.host != Uri.parse(ORIGIN).host) return null
        val name = url.lastPathSegment ?: ""
        val type = when (name.substringAfterLast('.')) { "html" -> "text/html"; "js" -> "text/javascript"; "wasm" -> "application/wasm"; else -> null }
        val file = type?.let {
            runCatching { context.assets.open(if (name == "index.html") "privatemode.html" else "privatemode/$name") }.getOrNull()
        }
        return if (file != null) WebResourceResponse(type, null, file)
        else WebResourceResponse("text/plain", null, 404, "Not Found", emptyMap(), ByteArrayInputStream(ByteArray(0)))
    }

    private companion object {
        const val ORIGIN = "https://appassets.androidplatform.net" // reserved by Google for content inside apps
        const val TIMEOUT = 150_000L
    }
}
