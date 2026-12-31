package app.boxapp.ai

import java.util.Locale
import kotlinx.serialization.Serializable

/** `language` is the English name of the language to answer in. */
data class RecognitionContext(val existingTags: List<String>, val multiple: Boolean, val language: String = phoneLanguage())

/** The first language in the phone's settings. */
fun phoneLanguage(locale: Locale = Locale.getDefault()): String = locale.getDisplayName(Locale.ENGLISH).ifEmpty { "English" }

@Serializable
data class Suggestion(
    val name: String,
    val description: String,
    val quantity: Int,
    val tags: List<String>,
    val newTag: String? = null,
    val manufacturer: String,
    val modelNumber: String,
)

/** Turns photos into item suggestions. Implement this to plug in another AI service. */
fun interface ItemRecognizer {
    suspend fun recognize(jpegs: List<ByteArray>, context: RecognitionContext): List<Suggestion>
}
