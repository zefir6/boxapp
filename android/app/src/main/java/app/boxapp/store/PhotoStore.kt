package app.boxapp.store

import app.boxapp.core.AppError
import app.boxapp.core.ImageTools
import java.io.File
import java.util.UUID
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** JPEG files belonging to drafts that are not uploaded yet. `shrink` is replaced in tests that run without Android. */
class PhotoStore(
    private val directory: File,
    private val shrink: (data: ByteArray, maxPixels: Int, quality: Int) -> ByteArray? = ImageTools::jpeg,
) {
    init { directory.mkdirs() }

    private fun file(name: String) = File(directory, name)

    /** Normalizes and stores a photo; returns its file name. */
    suspend fun add(data: ByteArray): String = withContext(Dispatchers.IO) {
        val jpeg = shrink(data, MAX_PIXELS, 85) ?: throw AppError("Could not read the photo")
        val name = "${UUID.randomUUID()}.jpg"
        runCatching { file(name).writeAtomically(jpeg) }.onFailure { throw AppError("Could not save the photo: ${it.message}") }
        name
    }

    /** A missing file is not a connection problem, so it must not surface as an IOException. */
    suspend fun load(name: String): ByteArray = withContext(Dispatchers.IO) {
        runCatching { file(name).readBytes() }.getOrElse { throw AppError("The photo is missing on this phone") }
    }

    /** Smaller versions for the AI: cheaper and faster, still sharp enough for labels. */
    suspend fun loadForAI(names: List<String>): List<ByteArray> = withContext(Dispatchers.IO) {
        names.mapNotNull { name -> runCatching { file(name).readBytes() }.getOrNull()?.let { shrink(it, 1568, 80) } }
    }

    fun delete(name: String) { file(name).delete() }

    fun deleteAll(except: Set<String>) = directory.list().orEmpty().filter { it !in except }.forEach(::delete)

    /** Enough for reading labels in Homebox while keeping uploads quick. */
    private companion object { const val MAX_PIXELS = 2560 }
}

/** A crash halfway leaves the old content intact. */
fun File.writeAtomically(data: ByteArray) {
    val temporary = File("$path.tmp")
    temporary.outputStream().use { it.write(data); it.fd.sync() }
    if (!temporary.renameTo(this)) throw java.io.IOException("Could not write $name")
}
