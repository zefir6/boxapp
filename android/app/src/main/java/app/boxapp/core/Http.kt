package app.boxapp.core

import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import okhttp3.Call
import okhttp3.Callback
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response

/** A failure with a message meant for the user. */
class AppError(message: String) : Exception(message)

class HttpError(val status: Int, detail: String) : Exception(
    when {
        status == 401 || status == 403 -> "Access denied ($status). Check the API key; it may have expired."
        detail.isEmpty() -> "Server error $status"
        else -> "$detail ($status)"
    },
)

/** True when the server could not be reached (directly or behind a proxy), so the work should simply wait. */
val Throwable.isConnectivity get() = if (this is HttpError) status in 502..504 else this is IOException
val Throwable.isAccessDenied get() = this is HttpError && (status == 401 || status == 403)
val Throwable.isCancelled get() = this is CancellationException

/** Text for the user; some network errors carry no message at all. */
val Throwable.text get() = message?.ifBlank { null } ?: if (isConnectivity) "Server not reachable" else "Unknown error"

val LenientJson = Json { ignoreUnknownKeys = true; explicitNulls = false }

object Http {
    private val quick = OkHttpClient.Builder().connectTimeout(15, TimeUnit.SECONDS).build()
    private val patient = quick.newBuilder().readTimeout(120, TimeUnit.SECONDS).writeTimeout(120, TimeUnit.SECONDS).build()

    /** `slow` is for uploads and AI answers. */
    suspend fun send(request: Request, slow: Boolean = false): ByteArray = suspendCancellableCoroutine { continuation ->
        val call = (if (slow) patient else quick).newCall(request)
        continuation.invokeOnCancellation { call.cancel() }
        call.enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) { if (continuation.isActive) continuation.resumeWithException(e) }
            override fun onResponse(call: Call, response: Response) {
                val result = runCatching {
                    response.use {
                        val body = it.body.bytes()
                        if (!it.isSuccessful) throw HttpError(it.code, errorMessage(body))
                        body
                    }
                }
                if (continuation.isActive) result.fold({ continuation.resume(it) }, { continuation.resumeWithException(it) })
            }
        })
    }

    /** Understands `{"error": "..."}` (Homebox) and `{"error": {"message": "..."}}` (Anthropic, OpenAI). */
    private fun errorMessage(body: ByteArray): String {
        val error = runCatching { (LenientJson.parseToJsonElement(body.decodeToString()) as? JsonObject)?.get("error") }.getOrNull()
        val text = if (error is JsonObject) error["message"] else error
        return (text as? JsonPrimitive)?.contentOrNull ?: ""
    }
}
