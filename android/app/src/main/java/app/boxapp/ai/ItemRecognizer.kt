package app.boxapp.ai

import kotlinx.serialization.Serializable

/** `language` null means "match the language of the existing tags". */
data class RecognitionContext(val existingTags: List<String>, val multiple: Boolean, val language: String? = null)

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
