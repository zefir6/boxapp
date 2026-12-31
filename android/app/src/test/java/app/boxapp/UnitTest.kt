package app.boxapp

import app.boxapp.ai.AIProvider
import app.boxapp.ai.ChatCompletionsRecognizer
import app.boxapp.ai.ClaudeRecognizer
import app.boxapp.ai.RecognitionContext
import app.boxapp.core.MemoryPrefs
import app.boxapp.core.clipped
import app.boxapp.store.AppSettings
import app.boxapp.store.NaturalOrder
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class UnitTest {
    @Test fun normalizesURL() {
        val cases = mapOf(
            "box.example.com" to "https://box.example.com",
            " https://box.example.com/ " to "https://box.example.com",
            "http://192.168.1.5:7745/api/v1/" to "http://192.168.1.5:7745",
            "https://example.com/homebox/api" to "https://example.com/homebox",
            "" to null, "ftp://x" to null, "https://" to null,
        )
        for ((input, expected) in cases) assertEquals(input, expected, AppSettings.normalize(input))
    }

    @Test fun parsesEnv() =
        assertEquals(mapOf("A" to "1", "B" to "x=y", "C" to "z"), AppSettings.parseEnv("# c\nA=1\nexport B=\"x=y\"\n\nC = 'z'\n"))

    @Test fun clipsWholeCharacters() {
        assertEquals("żó", "żółć".clipped(2))
        assertEquals("📦", "📦📦".clipped(1))
        assertEquals("ab", "ab".clipped(5))
    }

    @Test fun sortsNumbersByValue() =
        assertEquals(listOf("box 2", "Box 10", "Śruba", "Szafa"), listOf("Szafa", "Box 10", "Śruba", "box 2").sortedWith(NaturalOrder))

    @Test fun claudeRequestShape() {
        for (model in AIProvider.Claude.models) {
            val recognizer = ClaudeRecognizer("k", model.id, "https://ai")
            val context = RecognitionContext(emptyList(), true)
            val fallback = "haiku" !in model.id
            assertEquals(model.id, recognizer.body(listOf(byteArrayOf(1)), context)["model"]?.jsonPrimitive?.content)
            assertEquals(fallback, "fallbacks" in recognizer.body(emptyList(), context))
            assertEquals(fallback, recognizer.request(emptyList(), context).header("anthropic-beta") != null)
        }
    }

    @Test fun eachProviderRemembersItsOwnModelAndKey() {
        val prefs = MemoryPrefs()
        val secrets = MemoryPrefs()
        val settings = settings(prefs, secrets)
        settings.aiProvider = AIProvider.Privatemode
        assertNull(settings.recognizer) // no key yet
        settings.aiKey = "p"
        settings.aiModel = "deepseek-flash-latest"
        assertTrue(settings.needsAIConsent && settings.recognizer == null) // nothing is sent before the user agrees
        settings.allowAI()
        assertTrue(settings.recognizer is ChatCompletionsRecognizer)
        settings.aiProvider = AIProvider.OpenAI
        assertEquals("", settings.aiKey)
        assertEquals("gpt-6.2-sol", settings.aiModel)

        val reloaded = settings(prefs, secrets)
        assertEquals(AIProvider.OpenAI, reloaded.aiProvider)
        reloaded.aiProvider = AIProvider.Privatemode
        assertEquals("deepseek-flash-latest", reloaded.aiModel)
        assertEquals("p", reloaded.aiKey)
        assertTrue(!reloaded.needsAIConsent)
        reloaded.aiProvider = AIProvider.Claude
        reloaded.aiKey = "c"
        assertTrue(reloaded.needsAIConsent) // each company is asked about separately
    }

    @Test fun developerEnvironmentNeverReplacesWhatTheUserEntered() {
        val settings = settings()
        val env = mapOf("HOMEBOX_URL" to "https://a.example", "HOMEBOX_API" to "a", "OPENAI_API_KEY" to "o")
        settings.adoptEnvironment(env)
        assertEquals(AIProvider.OpenAI, settings.aiProvider)
        settings.setConnection("https://mine.example", "mine")
        settings.adoptEnvironment(env)
        assertEquals("https://mine.example", settings.serverURL)
        assertEquals("mine", settings.serverToken)
    }
}
