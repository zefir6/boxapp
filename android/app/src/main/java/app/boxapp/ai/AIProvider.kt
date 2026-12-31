package app.boxapp.ai

import app.boxapp.core.Http
import okhttp3.Request

data class AIModel(val id: String, val title: String)

/** Privatemode's attested connection; implemented by [PrivatemodeEngine]. */
interface PrivatemodeConnection {
    suspend fun verify(apiKey: String)
    suspend fun chatCompletion(apiKey: String, body: String): ByteArray
}

/** AI services the user can choose from. All listed models accept photos; the first one is the default. */
enum class AIProvider(val title: String, val environmentKey: String, val privacyNote: String, val models: List<AIModel>) {
    Claude(
        "Claude", "ANTHROPIC_API_KEY", "Photos you capture are sent to Anthropic.",
        listOf(
            AIModel("claude-opus-5-6", "Opus 5.6 (best)"),
            AIModel("claude-sonnet-5-6", "Sonnet 5.6 (cheaper)"),
            AIModel("claude-haiku-5-5", "Haiku 5.5 (cheapest)"),
        ),
    ),
    OpenAI(
        "OpenAI", "OPENAI_API_KEY", "Photos you capture are sent to OpenAI.",
        listOf(
            AIModel("gpt-6.2-sol", "GPT-6.2 Sol (balanced)"),
            AIModel("gpt-6.3-astra", "GPT-6.3 Astra (best)"),
            AIModel("gpt-6.1-terra", "GPT-6.1 Terra (cheaper)"),
            AIModel("gpt-6-luna", "GPT-6 Luna (cheapest)"),
        ),
    ),
    // The "latest" aliases keep working when Privatemode replaces a model.
    Privatemode(
        "Privatemode", "PRIVATEMODE_API_KEY",
        "Photos are encrypted on this phone and sent to Privatemode only after the app has verified their servers by remote attestation. If that check fails, nothing is sent.",
        listOf(
            AIModel("glm-flash-latest", "GLM Flash"),
            AIModel("deepseek-flash-latest", "DeepSeek Flash (preview)"),
        ),
    );

    /** Who receives the photos. */
    val company get() = when (this) {
        Claude -> "Anthropic"
        OpenAI -> "OpenAI"
        Privatemode -> "Privatemode (Edgeless Systems)"
    }

    val consentText get() = "To name and describe your things, BoxApp sends the photos you take and the names of your categories to $company, " +
        "using your own API key. Their privacy policy applies. You can turn this off in Settings at any time."

    private val baseURL get() = if (this == Claude) "https://api.anthropic.com" else "https://api.openai.com"

    fun make(apiKey: String, model: String, privatemode: PrivatemodeConnection, baseURL: String? = null): ItemRecognizer = when (this) {
        Claude -> ClaudeRecognizer(apiKey, model, baseURL ?: this.baseURL)
        OpenAI -> ChatCompletionsRecognizer.https(apiKey, model, baseURL ?: this.baseURL)
        Privatemode -> ChatCompletionsRecognizer(model) { privatemode.chatCompletion(apiKey, it) }
    }

    /** Finds out for free whether the key is accepted. For Privatemode this includes verifying their servers. */
    suspend fun checkKey(key: String, privatemode: PrivatemodeConnection, baseURL: String? = null) {
        if (this == Privatemode) return privatemode.verify(key)
        val request = Request.Builder().url("${baseURL ?: this.baseURL}/v1/models")
        if (this == Claude) request.header("x-api-key", key).header("anthropic-version", ClaudeRecognizer.API_VERSION)
        else request.header("Authorization", "Bearer $key")
        Http.send(request.build())
    }

    val keyAcceptedMessage get() = if (this == Privatemode) "Servers verified and key accepted" else "$title accepted the key"
}
