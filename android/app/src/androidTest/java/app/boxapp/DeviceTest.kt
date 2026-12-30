package app.boxapp

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import androidx.test.platform.app.InstrumentationRegistry
import app.boxapp.ai.PrivatemodeEngine
import app.boxapp.ai.RecognitionContext
import app.boxapp.ai.AIProvider
import app.boxapp.core.HttpError
import app.boxapp.core.ImageTools
import app.boxapp.core.LabelFormat
import app.boxapp.core.LabelPdf
import app.boxapp.core.PlaceLabel
import app.boxapp.core.SecretPrefs
import com.google.zxing.BinaryBitmap
import com.google.zxing.DecodeHintType
import com.google.zxing.RGBLuminanceSource
import com.google.zxing.common.HybridBinarizer
import com.google.zxing.multi.qrcode.QRCodeMultiReader
import java.io.ByteArrayOutputStream
import java.io.File
import kotlin.math.abs
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Assume.assumeTrue
import org.junit.Test

/** Parts that need real Android: PDF, images, the secure key store and the web view. */
class DeviceTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext

    private fun labels(count: Int) = List(count) {
        PlaceLabel("Pudło $it", "Garaż › Regał", "https://homebox.example.com/location/ff60f269-5681-4f96-ae32-7bacdfa2${1000 + it}")
    }

    /** Reads the codes back from the finished pages, as a camera would. */
    private fun scan(pdf: ByteArray, format: LabelFormat): List<Set<String>> {
        val file = File(context.cacheDir, "test.pdf").apply { writeBytes(pdf) }
        PdfRenderer(ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)).use { document ->
            return List(document.pageCount) { index ->
                document.openPage(index).use { page ->
                    assertTrue(abs(page.width - format.pageWidth) < 1 && abs(page.height - format.pageHeight) < 1)
                    val bitmap = Bitmap.createBitmap(page.width * 4, page.height * 4, Bitmap.Config.ARGB_8888).apply { eraseColor(Color.WHITE) }
                    page.render(bitmap, null, null, PdfRenderer.Page.RENDER_MODE_FOR_PRINT)
                    val pixels = IntArray(bitmap.width * bitmap.height)
                    bitmap.getPixels(pixels, 0, bitmap.width, 0, 0, bitmap.width, bitmap.height)
                    val source = BinaryBitmap(HybridBinarizer(RGBLuminanceSource(bitmap.width, bitmap.height, pixels)))
                    QRCodeMultiReader().decodeMultiple(source, mapOf(DecodeHintType.TRY_HARDER to true)).map { it.text }.toSet()
                }
            }
        }
    }

    @Test fun printedCodesAreReadable() {
        for (format in LabelFormat.entries) {
            val labels = labels(1)
            assertEquals(listOf(setOf(labels[0].url)), scan(LabelPdf.make(labels, format), format))
        }
    }

    @Test fun startsNewPageWhenFull() {
        val labels = labels(9)
        val pages = scan(LabelPdf.make(labels, LabelFormat.Large), LabelFormat.Large)
        assertEquals(listOf(labels.take(8).map { it.url }.toSet(), setOf(labels[8].url)), pages)
    }

    @Test fun longNamesKeepTheCodeReadable() {
        val label = labels(1)[0].copy(name = "Bardzo długa nazwa pudełka ".repeat(9), location = "Bardzodługanazwabezspacji".repeat(5))
        assertEquals(listOf(setOf(label.url)), scan(LabelPdf.make(listOf(label), LabelFormat.Roll), LabelFormat.Roll))
    }

    @Test fun photosAreShrunkTurnedUprightAndStripped() {
        val bitmap = Bitmap.createBitmap(400, 200, Bitmap.Config.ARGB_8888)
        Canvas(bitmap).drawColor(Color.RED)
        val plain = ByteArrayOutputStream().also { bitmap.compress(Bitmap.CompressFormat.JPEG, 90, it) }.toByteArray()
        // Exif segment saying "turn by 90 degrees" (orientation 6), inserted after the start marker.
        val exif = "Exif\u0000\u0000MM\u0000*\u0000\u0000\u0000\u0008\u0000\u0001\u0001\u0012\u0000\u0003\u0000\u0000\u0000\u0001\u0000\u0006\u0000\u0000\u0000\u0000\u0000\u0000"
            .toByteArray(Charsets.ISO_8859_1)
        val turned = plain.copyOf(2) + byteArrayOf(-1, 0xE1.toByte(), 0, (exif.size + 2).toByte()) + exif + plain.drop(2)

        val result = ImageTools.jpeg(turned, 100)!!
        val image = ImageTools.bitmap(result, 1000)!!
        assertEquals(50 to 100, image.width to image.height)
        assertFalse("Exif" in result.toString(Charsets.ISO_8859_1))
    }

    @Test fun secretsAreStoredEncrypted() {
        val key = "test-${System.nanoTime()}"
        SecretPrefs(context)[key] = "żółty-secret"
        assertEquals("żółty-secret", SecretPrefs(context)[key])
        val file = File(context.dataDir, "shared_prefs/secrets.xml")
        repeat(50) { if (file.exists() && key in file.readText()) return@repeat else Thread.sleep(20) }
        assertTrue(key in file.readText())
        assertFalse("secret<" in file.readText())
        SecretPrefs(context)[key] = ""
        assertEquals("", SecretPrefs(context)[key])
    }

    /** The SDK has to start, verify the servers and get as far as presenting the key. Needs internet. */
    @Test fun privatemodeRejectsWrongKey() = runBlocking {
        try { PrivatemodeEngine(context).verify("00000000-0000-0000-0000-000000000000"); fail("Accepted a wrong key") }
        catch (error: HttpError) { assertEquals(401, error.status) }
    }

    @Test fun privatemodeRecognizesWithRealKey() = runBlocking {
        val key = InstrumentationRegistry.getArguments().getString("privatemodeKey")
        assumeTrue("No Privatemode key", !key.isNullOrEmpty())
        val bitmap = Bitmap.createBitmap(400, 400, Bitmap.Config.ARGB_8888).apply { eraseColor(Color.RED) }
        val jpeg = ByteArrayOutputStream().also { bitmap.compress(Bitmap.CompressFormat.JPEG, 90, it) }.toByteArray()
        val provider = AIProvider.Privatemode
        val recognizer = provider.make(key!!, provider.models[0].id, PrivatemodeEngine(context))
        assertTrue(recognizer.recognize(listOf(jpeg), RecognitionContext(listOf("Tools"), false)).isNotEmpty())
    }
}
