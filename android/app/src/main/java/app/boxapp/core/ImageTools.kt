package app.boxapp.core

import android.graphics.Bitmap
import android.graphics.ImageDecoder
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import kotlin.math.max
import kotlin.math.roundToInt

object ImageTools {
    /** Decodes, rotates upright and downsizes. Re-encoding also drops metadata such as GPS position. */
    fun jpeg(data: ByteArray, maxPixels: Int, quality: Int = 85): ByteArray? {
        val bitmap = bitmap(data, maxPixels) ?: return null
        val out = ByteArrayOutputStream()
        val done = bitmap.compress(Bitmap.CompressFormat.JPEG, quality, out)
        bitmap.recycle()
        return if (done) out.toByteArray() else null
    }

    fun bitmap(data: ByteArray, maxPixels: Int): Bitmap? = runCatching {
        ImageDecoder.decodeBitmap(ImageDecoder.createSource(ByteBuffer.wrap(data))) { decoder, info, _ ->
            val scale = maxPixels.toDouble() / max(info.size.width, info.size.height)
            if (scale < 1) {
                decoder.setTargetSize(max(1, (info.size.width * scale).roundToInt()), max(1, (info.size.height * scale).roundToInt()))
            }
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
        }
    }.getOrNull()
}
