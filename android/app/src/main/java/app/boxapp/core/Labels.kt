package app.boxapp.core

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Typeface
import android.graphics.pdf.PdfDocument
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import android.text.TextUtils
import com.google.zxing.BarcodeFormat
import com.google.zxing.EncodeHintType
import com.google.zxing.qrcode.QRCodeWriter
import com.google.zxing.qrcode.decoder.ErrorCorrectionLevel
import java.io.ByteArrayOutputStream
import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/** What is printed for one container. `location` is where it is, e.g. "Garage › Shelf", and may be empty. */
data class PlaceLabel(val name: String, val location: String, val url: String)

/** Label sizes in millimetres and how many fit on a page. */
enum class LabelFormat(val title: String, val widthMm: Double, val heightMm: Double, val columns: Int, val rows: Int) {
    Small("A4, 24 per page (70 × 37 mm)", 70.0, 37.0, 3, 8),
    Large("A4, 8 per page (105 × 74 mm)", 105.0, 74.0, 2, 4),
    Roll("Label printer (62 × 29 mm)", 62.0, 29.0, 1, 1);

    val perPage get() = columns * rows
    val width get() = points(widthMm)
    val height get() = points(heightMm)
    val pageWidth get() = if (this == Roll) width else points(210.0)
    val pageHeight get() = if (this == Roll) height else points(297.0)

    fun frame(index: Int): RectF {
        val left = (pageWidth - width * columns) / 2 + width * (index % columns)
        val top = (pageHeight - height * rows) / 2 + height * (index / columns)
        return RectF(left, top, left + width, top + height)
    }

    private fun points(mm: Double) = (mm * 72 / 25.4).toFloat()
}

/** Draws container labels: QR code on the left, name and location on the right. */
object LabelPdf {
    fun make(labels: List<PlaceLabel>, format: LabelFormat): ByteArray {
        val document = PdfDocument()
        try {
            labels.chunked(format.perPage).forEachIndexed { number, onPage ->
                val info = PdfDocument.PageInfo.Builder(format.pageWidth.roundToInt(), format.pageHeight.roundToInt(), number + 1).create()
                val page = document.startPage(info)
                onPage.forEachIndexed { index, label ->
                    val frame = format.frame(index)
                    if (format.perPage > 1) page.canvas.drawRect(frame, cuttingGuide)
                    draw(page.canvas, label, frame)
                }
                document.finishPage(page)
            }
            return ByteArrayOutputStream().also(document::writeTo).toByteArray()
        } finally { document.close() }
    }

    fun preview(label: PlaceLabel, format: LabelFormat, scale: Float = 4f): Bitmap {
        val bitmap = Bitmap.createBitmap((format.width * scale).roundToInt(), (format.height * scale).roundToInt(), Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        canvas.drawColor(Color.WHITE)
        canvas.scale(scale, scale)
        draw(canvas, label, RectF(0f, 0f, format.width, format.height))
        return bitmap
    }

    private val cuttingGuide = Paint().apply { style = Paint.Style.STROKE; strokeWidth = 0.25f; color = Color.rgb(217, 217, 217) }

    private fun draw(canvas: Canvas, label: PlaceLabel, frame: RectF) {
        // Generous, because many printers cannot print close to the paper edge.
        val area = RectF(frame).apply { inset(frame.height() * 0.13f, frame.height() * 0.13f) }
        val side = min(area.height(), area.width() * 0.55f)
        drawCode(canvas, label.url, area.left, area.centerY() - side / 2, side)

        val gap = frame.height() * 0.1f
        val width = area.width() - side - gap
        val location = label.location.ifEmpty { null }?.let { fitted(it, false, frame.height() * 0.09f, width, area.height() * 0.35f) }
        val locationHeight = location?.let { it.height + gap * 0.4f } ?: 0f
        val name = fitted(label.name, true, frame.height() * 0.22f, width, area.height() - locationHeight)
        val x = area.left + side + gap
        val y = area.centerY() - (name.height + locationHeight) / 2
        drawText(canvas, name, x, y)
        if (location != null) drawText(canvas, location, x, y + name.height + gap * 0.4f)
    }

    private fun drawText(canvas: Canvas, text: StaticLayout, x: Float, y: Float) {
        canvas.save()
        canvas.translate(x, y)
        text.draw(canvas)
        canvas.restore()
    }

    /** Shrinks the text until it fits without breaking words; very long text ends in "…". */
    private fun fitted(text: String, bold: Boolean, start: Float, width: Float, height: Float): StaticLayout {
        val smallest = 5f
        val paint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.BLACK
            typeface = if (bold) Typeface.DEFAULT_BOLD else Typeface.DEFAULT
            textSize = max(start, smallest)
        }
        fun layout(maxLines: Int) = StaticLayout.Builder.obtain(text, 0, text.length, paint, max(1, width.toInt()))
            .setAlignment(Layout.Alignment.ALIGN_NORMAL).setIncludePad(false)
            .setMaxLines(maxLines).setEllipsize(TextUtils.TruncateAt.END).build()
        while (true) {
            val result = layout(Int.MAX_VALUE)
            val widestWord = text.split(' ').maxOf(paint::measureText)
            if (result.height <= height && widestWord <= width.toInt()) return result
            if (paint.textSize <= smallest) return layout(max(1, (height / ceil(paint.fontSpacing)).toInt()))
            paint.textSize = max(paint.textSize - 0.5f, smallest)
        }
    }

    /** One path of rectangles, so the code stays sharp at any printer resolution and has no seams. */
    private fun drawCode(canvas: Canvas, text: String, left: Float, top: Float, side: Float) {
        val hints = mapOf(EncodeHintType.ERROR_CORRECTION to ErrorCorrectionLevel.M, EncodeHintType.MARGIN to 0)
        val code = QRCodeWriter().encode(text, BarcodeFormat.QR_CODE, 0, 0, hints)
        val module = side / code.width
        val path = Path()
        for (y in 0 until code.height) {
            var x = 0
            while (x < code.width) {
                val start = x
                while (x < code.width && code[x, y]) x++
                if (x > start) path.addRect(left + start * module, top + y * module, left + x * module, top + (y + 1) * module, Path.Direction.CW)
                x++
            }
        }
        canvas.drawPath(path, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.BLACK })
    }
}
