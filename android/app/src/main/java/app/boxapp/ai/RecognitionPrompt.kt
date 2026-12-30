package app.boxapp.ai

import app.boxapp.core.AppError
import app.boxapp.core.LenientJson
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.add
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/** Instructions and answer format shared by all AI services. Keep in step with RecognitionPrompt.swift. */
object RecognitionPrompt {
    fun text(context: RecognitionContext): String {
        val scope = if (context.multiple) {
            "The photos show several different things. Return one entry per distinct kind of object the owner would want to find later; group identical objects using quantity. Ignore the background, furniture and the box or shelf holding them."
        } else {
            "All photos show the same single item, possibly from different angles or with its label. Return exactly one entry, for the main subject. Ignore the background."
        }
        val language = context.language?.let { "Write name, description and newTag in $it." }
            ?: "Write name, description and newTag in the language the existing tags are written in."
        return """
            These photos are for a home inventory. The entries are used to search for things later.
            $scope

            - name: short and specific, as the owner would search for it. Include brand or model if legible.
            - description: one or two factual sentences with details that help identify it: colour, material, size, type, condition, contents. No filler.
            - quantity: how many identical pieces are visible.
            - tags: the existing tags that fit, copied exactly. Usually one or two; empty if none fit.
            - newTag: a short general category, only if no existing tag fits; otherwise null.
            - manufacturer, modelNumber: only if legible or unmistakable in the photo; otherwise an empty string.

            $language

            Existing tags:
        """.trimIndent() + "\n" + context.existingTags.joinToString("\n").ifEmpty { "(none)" }
    }

    val schema: JsonObject = run {
        val string = buildJsonObject { put("type", "string") }
        val properties = buildJsonObject {
            put("name", string)
            put("description", string)
            put("quantity", buildJsonObject { put("type", "integer") })
            put("tags", buildJsonObject { put("type", "array"); put("items", string) })
            put("newTag", buildJsonObject { put("type", buildJsonArray { add("string"); add("null") }) })
            put("manufacturer", string)
            put("modelNumber", string)
        }
        val item = objectSchema(properties)
        objectSchema(buildJsonObject { put("items", buildJsonObject { put("type", "array"); put("items", item) }) })
    }

    private fun objectSchema(properties: JsonObject) = buildJsonObject {
        put("type", "object")
        put("additionalProperties", false)
        put("required", buildJsonArray { properties.keys.forEach { add(JsonPrimitive(it)) } })
        put("properties", properties)
    }

    @Serializable private class Payload(val items: List<Suggestion>)

    fun parse(text: String?): List<Suggestion> =
        runCatching { LenientJson.decodeFromString<Payload>(text!!).items }.getOrElse { throw AppError(UNUSABLE) }

    const val UNUSABLE = "The AI returned an unusable answer"
    const val DECLINED = "The AI declined to describe this photo"
    const val CUT_OFF = "The AI answer was cut off. Try fewer things per photo."
}

/** Decodes the envelope around an answer. */
internal inline fun <reified T> decodeAnswer(data: ByteArray): T =
    runCatching { LenientJson.decodeFromString<T>(data.decodeToString()) }.getOrElse { throw AppError(RecognitionPrompt.UNUSABLE) }
