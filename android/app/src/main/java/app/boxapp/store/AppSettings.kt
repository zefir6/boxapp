package app.boxapp.store

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.boxapp.ai.AIProvider
import app.boxapp.ai.ItemRecognizer
import app.boxapp.ai.PrivatemodeConnection
import app.boxapp.backend.BackendKind
import app.boxapp.backend.HomeboxBackend
import app.boxapp.backend.InventoryBackend
import app.boxapp.backend.LocalBackend
import app.boxapp.core.Prefs
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

/** The main screens, in the order of the bar at the bottom. */
enum class Tab { Capture, Inbox, Items, Browse, Settings }

/** Connection and AI settings. Keys live in `secrets`, the rest in `prefs`. */
class AppSettings(
    private val prefs: Prefs,
    private val secrets: Prefs,
    private val privatemode: PrivatemodeConnection,
    /** The inventory kept on this phone, used when there is no server. */
    val library: LocalBackend,
) {
    var backendKind by mutableStateOf(BackendKind.entries.firstOrNull { it.name == prefs["backendKind"] } ?: BackendKind.Local); private set
    var serverURL by mutableStateOf(prefs["serverURL"]); private set
    var serverToken by mutableStateOf(secrets["serverToken"]); private set

    private var provider by mutableStateOf(AIProvider.entries.firstOrNull { it.name == prefs["aiProvider"] } ?: AIProvider.Claude)
    private val keys = mutableStateMapOf<AIProvider, String>()
    private val models = mutableStateMapOf<AIProvider, String>()
    private var language by mutableStateOf(prefs["aiLanguage"])
    private var saveUnseen by mutableStateOf(prefs["autoSave"] == "true")
    private var aiWanted by mutableStateOf(prefs["useAI"] != "false")
    private var recognizeUnasked by mutableStateOf(prefs["autoRecognize"] != "false")
    private var singlePhotos by mutableStateOf(prefs["onePhotoPerItem"] == "true")
    private var firstTab by mutableStateOf(Tab.entries.firstOrNull { it.name == prefs["startTab"] } ?: Tab.Capture)
    private var aiBaseURL: String? = null

    init {
        for (provider in AIProvider.entries) {
            keys[provider] = secrets["aiKey.$provider"]
            // Forget a stored model that is no longer offered.
            models[provider] = (provider.models.firstOrNull { it.id == prefs["aiModel.$provider"] } ?: provider.models[0]).id
        }
    }

    var aiProvider: AIProvider
        get() = provider
        set(value) { provider = value; prefs["aiProvider"] = value.name }

    /** Key and model of the selected provider; each provider remembers its own. */
    var aiKey: String
        get() = keys[provider] ?: ""
        set(value) = setKey(provider, value)
    var aiModel: String
        get() = models[provider] ?: provider.models[0].id
        set(value) { models[provider] = value; prefs["aiModel.$provider"] = value }

    private fun setKey(provider: AIProvider, key: String) { keys[provider] = key; secrets["aiKey.$provider"] = key.trim() }

    /** Empty means the phone's language. */
    var aiLanguage: String
        get() = language
        set(value) { language = value; prefs["aiLanguage"] = value }

    /** Upload as soon as the AI has answered, without a review step. */
    var autoSave: Boolean
        get() = saveUnseen
        set(value) { saveUnseen = value; prefs["autoSave"] = value.toString() }

    /** Off: nothing is ever sent to an AI and the user types everything. */
    var useAI: Boolean
        get() = aiWanted
        set(value) { aiWanted = value; prefs["useAI"] = value.toString() }

    /** Providers the user allowed to receive photos. Asked once for each. */
    private var allowedProviders by mutableStateOf(prefs["allowedAIProviders"].split(',').toSet())
    /** The AI is set up, but the user has not been asked yet. */
    val needsAIConsent get() = useAI && aiKey.isNotBlank() && provider.name !in allowedProviders
    fun allowAI() { allowedProviders = allowedProviders + provider.name; prefs["allowedAIProviders"] = allowedProviders.joinToString(",") }

    /** Start the AI by itself when something reaches the inbox; otherwise it waits to be asked. */
    var autoRecognize: Boolean
        get() = recognizeUnasked
        set(value) { recognizeUnasked = value; prefs["autoRecognize"] = value.toString() }

    /** Every photo goes to the inbox as an item of its own right away, without tapping Done. */
    var onePhotoPerItem: Boolean
        get() = singlePhotos
        set(value) { singlePhotos = value; prefs["onePhotoPerItem"] = value.toString() }

    /** The screen shown when the app is opened. */
    var startTab: Tab
        get() = firstTab
        set(value) { firstTab = value; prefs["startTab"] = value.name }

    // Test seams.
    var backendOverride: InventoryBackend? = null
    var recognizerOverride: ItemRecognizer? = null

    val isConnected get() = backend != null

    val backend: InventoryBackend?
        get() {
            backendOverride?.let { return it }
            if (backendKind == BackendKind.Local) return library
            val url = normalize(serverURL) ?: return null
            return if (serverToken.isEmpty()) null else HomeboxBackend(url, serverToken)
        }

    val recognizer: ItemRecognizer?
        get() = if (!useAI) null else recognizerOverride ?: aiKey.trim().takeIf { it.isNotEmpty() && !needsAIConsent }?.let { provider.make(it, aiModel, privatemode, aiBaseURL) }

    suspend fun checkAIKey() = provider.checkKey(aiKey.trim(), privatemode, aiBaseURL)

    /** Works without a server from now on. The address and key stay, for switching back. */
    fun setLocal() {
        backendKind = BackendKind.Local
        prefs["backendKind"] = backendKind.name
    }

    fun setConnection(url: String, token: String) {
        backendKind = BackendKind.Homebox
        serverURL = normalize(url) ?: url.trim()
        serverToken = token.trim()
        prefs["backendKind"] = backendKind.name
        prefs["serverURL"] = serverURL
        secrets["serverToken"] = serverToken
    }

    /** Fills empty settings from a .env file, which only Debug builds carry. With `replacing` it wins outright, for tests. */
    fun adoptEnvironment(env: Map<String, String>, replacing: Boolean = false) {
        val url = env["HOMEBOX_URL"]
        val token = env["HOMEBOX_API"]
        if (url != null && token != null && (replacing || serverURL.isEmpty() && serverToken.isEmpty())) {
            setConnection(url, token)
        }
        for (provider in AIProvider.entries) {
            if (replacing || keys[provider].isNullOrEmpty()) setKey(provider, env[provider.environmentKey] ?: "")
        }
        // Without an explicit choice, use whichever service has a key.
        if (replacing || prefs["aiProvider"].isEmpty()) AIProvider.entries.firstOrNull { !keys[it].isNullOrEmpty() }?.let { aiProvider = it }
        if (replacing) aiBaseURL = env["AI_BASE_URL"]
    }

    companion object {
        /** Accepts what people paste: missing scheme, trailing slash, or the API path. */
        fun normalize(input: String): String? {
            var text = input.trim()
            if (text.isEmpty()) return null
            if ("://" !in text) text = "https://$text"
            text = text.trimEnd('/')
            for (suffix in listOf("/api/v1", "/api")) text = text.removeSuffix(suffix)
            return if (text.toHttpUrlOrNull() != null) text else null
        }

        fun parseEnv(text: String): Map<String, String> = text.lines().filter { !it.trim().startsWith("#") && '=' in it }.associate { line ->
            line.substringBefore('=').trim().removePrefix("export ").trim() to line.substringAfter('=').trim().trim('"', '\'')
        }
    }
}
