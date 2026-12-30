package app.boxapp.ai

import app.boxapp.core.AppError
import app.boxapp.core.Http
import java.util.Base64
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.addJsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import kotlinx.serialization.json.putJsonObject
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody

class ClaudeRecognizer(private val apiKey: String, private val model: String, private val baseURL: String) : ItemRecognizer {
    /** Haiku has no server-side refusal fallback. */
    private val supportsFallback get() = "haiku" !in model

    @Serializable private class Answer(val content: List<Block>, @SerialName("stop_reason") val stopReason: String? = null)
    @Serializable private class Block(val type: String, val text: String? = null)

    override suspend fun recognize(jpegs: List<ByteArray>, context: RecognitionContext): List<Suggestion> {
        val request = request(jpegs, context)
        // Schema enforcement can fail sporadically and is documented as worth one resend.
        repeat(2) {
            val answer = decodeAnswer<Answer>(Http.send(request, slow = true))
            when (answer.stopReason) {
                "schema_enforcement_failed" -> return@repeat
                "refusal" -> throw AppError(RecognitionPrompt.DECLINED)
                "max_tokens" -> throw AppError(RecognitionPrompt.CUT_OFF)
            }
            return RecognitionPrompt.parse(answer.content.lastOrNull { it.type == "text" }?.text)
        }
        throw AppError(RecognitionPrompt.UNUSABLE)
    }

    fun request(jpegs: List<ByteArray>, context: RecognitionContext): Request {
        val body = body(jpegs, context).toString().toRequestBody("application/json".toMediaType())
        return Request.Builder().url("$baseURL/v1/messages").post(body)
            .header("x-api-key", apiKey).header("anthropic-version", API_VERSION)
            .apply { if (supportsFallback) header("anthropic-beta", "server-side-fallback-2026-07-01") }.build()
    }

    fun body(jpegs: List<ByteArray>, context: RecognitionContext) = buildJsonObject {
        put("model", model)
        put("max_tokens", 16000)
        putJsonArray("messages") {
            addJsonObject {
                put("role", "user")
                putJsonArray("content") {
                    for (jpeg in jpegs) addJsonObject {
                        put("type", "image")
                        putJsonObject("source") {
                            put("type", "base64")
                            put("media_type", "image/jpeg")
                            put("data", Base64.getEncoder().encodeToString(jpeg))
                        }
                    }
                    addJsonObject { put("type", "text"); put("text", RecognitionPrompt.text(context)) }
                }
            }
        }
        putJsonObject("output_config") {
            put("effort", "low")
            putJsonObject("format") { put("type", "json_schema"); put("schema", RecognitionPrompt.schema) }
        }
        if (supportsFallback) put("fallbacks", "default")
    }

    companion object { const val API_VERSION = "2026-10-21" }
}
