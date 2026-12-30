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

/** OpenAI's Chat Completions API, also spoken by Privatemode and many others. `send` delivers the JSON request. */
class ChatCompletionsRecognizer(private val model: String, private val send: suspend (body: String) -> ByteArray) : ItemRecognizer {
    @Serializable private class Answer(val choices: List<Choice>)
    @Serializable private class Choice(val message: Message, @SerialName("finish_reason") val finishReason: String? = null)
    @Serializable private class Message(val content: String? = null, val refusal: String? = null)

    override suspend fun recognize(jpegs: List<ByteArray>, context: RecognitionContext): List<Suggestion> {
        val choice = decodeAnswer<Answer>(send(body(jpegs, context).toString())).choices.firstOrNull()
            ?: throw AppError(RecognitionPrompt.UNUSABLE)
        if (choice.message.refusal != null || choice.finishReason == "content_filter") throw AppError(RecognitionPrompt.DECLINED)
        if (choice.finishReason == "length") throw AppError(RecognitionPrompt.CUT_OFF)
        return RecognitionPrompt.parse(choice.message.content)
    }

    fun body(jpegs: List<ByteArray>, context: RecognitionContext) = buildJsonObject {
        put("model", model)
        put("max_completion_tokens", 16000)
        put("reasoning_effort", "low")
        putJsonArray("messages") {
            addJsonObject {
                put("role", "user")
                putJsonArray("content") {
                    for (jpeg in jpegs) addJsonObject {
                        put("type", "image_url")
                        putJsonObject("image_url") { put("url", "data:image/jpeg;base64," + Base64.getEncoder().encodeToString(jpeg)) }
                    }
                    addJsonObject {
                        put("type", "text")
                        // Privatemode asks for JSON to be mentioned in the prompt as well as in the schema.
                        put("text", RecognitionPrompt.text(context) + "\n\nAnswer with JSON only: an object whose \"items\" array holds the entries.")
                    }
                }
            }
        }
        putJsonObject("response_format") {
            put("type", "json_schema")
            putJsonObject("json_schema") { put("name", "inventory_items"); put("strict", true); put("schema", RecognitionPrompt.schema) }
        }
    }

    companion object {
        fun https(apiKey: String, model: String, baseURL: String) = ChatCompletionsRecognizer(model) { body ->
            val request = Request.Builder().url("$baseURL/v1/chat/completions").header("Authorization", "Bearer $apiKey")
                .post(body.toRequestBody("application/json".toMediaType())).build()
            Http.send(request, slow = true)
        }
    }
}
