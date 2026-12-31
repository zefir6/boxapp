package app.boxapp.ui

import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.os.CancellationSignal
import android.os.ParcelFileDescriptor
import android.print.PageRange
import android.print.PrintAttributes
import android.print.PrintDocumentAdapter
import android.print.PrintDocumentInfo
import android.print.PrintManager
import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Print
import androidx.compose.material.icons.rounded.Remove
import androidx.compose.material.icons.rounded.Share
import androidx.compose.material3.Button
import androidx.compose.material3.Checkbox
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp
import androidx.core.content.FileProvider
import app.boxapp.backend.BackendKind
import app.boxapp.core.LabelFormat
import app.boxapp.core.LabelPdf
import app.boxapp.core.PlaceLabel
import java.io.File
import java.io.FileOutputStream
import kotlin.math.roundToInt
import kotlinx.coroutines.launch

/** Preview, print or share the QR labels of the given containers. */
@Composable
fun LabelsScreen(placeIDs: List<String>, onClose: () -> Unit) {
    val store = LocalStore.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var format by rememberEnum("labelFormat", LabelFormat.Small)
    var copies by remember { mutableIntStateOf(1) }
    val labels = placeIDs.mapNotNull(store::label)
    val printed = labels.flatMap { label -> List(copies) { label } }

    FullScreen(if (placeIDs.size == 1) "QR label" else "QR labels", onClose, actions = { TextButton(onClose) { Text("Done") } }) { padding ->
        Column(Modifier.verticalScroll(rememberScrollState()).padding(padding).padding(16.dp), Arrangement.spacedBy(12.dp)) {
            labels.firstOrNull()?.let { first ->
                Image(
                    remember(first, format) { LabelPdf.preview(first, format) }.asImageBitmap(), "Label for ${first.name}",
                    Modifier.fillMaxWidth().clip(RoundedCornerShape(8.dp)).testTag("labelPreview"), contentScale = ContentScale.FillWidth,
                )
                Text(
                    (if (labels.size > 1) "First of ${labels.size} labels. " else "")
                        + "Scan it with a phone's camera to open the container in ${store.settings.backendKind.title}.",
                    style = MaterialTheme.typography.bodySmall,
                )
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Button({ print(context, printed, format) }, Modifier.weight(1f)) { Icon(Icons.Rounded.Print, null, Modifier.padding(end = 8.dp)); Text("Print") }
                    OutlinedButton({ share(context, printed, format) }, Modifier.weight(1f)) { Icon(Icons.Rounded.Share, null, Modifier.padding(end = 8.dp)); Text("Share PDF") }
                }
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("Copies of each: $copies", Modifier.weight(1f))
                    IconButton({ copies-- }, enabled = copies > 1) { Icon(Icons.Rounded.Remove, "Fewer copies") }
                    IconButton({ copies++ }, enabled = copies < 10) { Icon(Icons.Rounded.Add, "More copies") }
                }
                for (choice in LabelFormat.entries) Row(
                    Modifier.fillMaxWidth().clickable { format = choice }, verticalAlignment = Alignment.CenterVertically,
                ) {
                    RadioButton(format == choice, { format = choice })
                    Text(choice.title)
                }
            }
            if (labels.size < placeIDs.size) {
                if (store.isSyncing) LinearProgressIndicator(Modifier.fillMaxWidth()) else {
                    Text(store.syncError ?: "Not on the server yet.", color = warning)
                    Button({ scope.launch { store.sync() } }) { Text("Sync now") }
                }
                if (store.settings.backendKind != BackendKind.Local) Text("A label needs the container to be on the server first. If you are offline, make it later under Browse.", style = MaterialTheme.typography.bodySmall)
            }
        }
    }
}

/** Choose several containers to print on one sheet. */
@Composable
fun LabelSelectionScreen(onClose: () -> Unit) {
    val store = LocalStore.current
    val places = store.placeTree.filter { !it.first.isLocal }
    var selected by remember { mutableStateOf(emptySet<String>()) }
    var showing by remember { mutableStateOf(false) }
    val chosen = places.map { it.first.id }.filter { it in selected }

    FullScreen("QR labels", onClose, actions = {
        val all = chosen.size == places.size
        TextButton({ selected = if (all) emptySet() else places.map { it.first.id }.toSet() }) { Text(if (all) "Select none" else "Select all") }
        TextButton({ showing = true }, enabled = chosen.isNotEmpty()) { Text("Next") }
    }) { padding ->
        LazyColumn(contentPadding = padding) {
            items(places, key = { it.first.id }) { (place, depth) ->
                fun toggle() { selected = if (place.id in selected) selected - place.id else selected + place.id }
                ListRow(
                    { Text(place.name) }, Modifier.clickable(onClick = ::toggle).padding(start = 18.dp * depth),
                    trailingContent = { Checkbox(place.id in selected, { toggle() }) },
                )
            }
        }
    }
    if (showing) LabelsScreen(chosen) { showing = false; onClose() }
}

private fun share(context: Context, labels: List<PlaceLabel>, format: LabelFormat) {
    val file = File(File(context.cacheDir, "labels").apply { mkdirs() }, "QR labels.pdf")
    file.writeBytes(LabelPdf.make(labels, format))
    val uri = FileProvider.getUriForFile(context, "${context.packageName}.files", file)
    val intent = Intent(Intent.ACTION_SEND).setType("application/pdf").putExtra(Intent.EXTRA_STREAM, uri).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    intent.clipData = android.content.ClipData.newRawUri(null, uri)
    context.startActivity(Intent.createChooser(intent, null))
}

private fun print(context: Context, labels: List<PlaceLabel>, format: LabelFormat) {
    fun mils(mm: Double) = (mm / 25.4 * 1000).roundToInt()
    val paper = if (format == LabelFormat.Roll) PrintAttributes.MediaSize("label", "62 × 29 mm", mils(format.widthMm), mils(format.heightMm))
    else PrintAttributes.MediaSize.ISO_A4
    val attributes = PrintAttributes.Builder().setMediaSize(paper).setMinMargins(PrintAttributes.Margins.NO_MARGINS)
        .setColorMode(PrintAttributes.COLOR_MODE_MONOCHROME).build()
    val pages = (labels.size + format.perPage - 1) / format.perPage
    val adapter = object : PrintDocumentAdapter() {
        override fun onLayout(old: PrintAttributes?, new: PrintAttributes, cancel: CancellationSignal, callback: LayoutResultCallback, extras: Bundle?) =
            callback.onLayoutFinished(
                PrintDocumentInfo.Builder("QR labels.pdf").setContentType(PrintDocumentInfo.CONTENT_TYPE_DOCUMENT).setPageCount(pages).build(), old != new,
            )

        override fun onWrite(ranges: Array<PageRange>, target: ParcelFileDescriptor, cancel: CancellationSignal, callback: WriteResultCallback) =
            runCatching { FileOutputStream(target.fileDescriptor).use { it.write(LabelPdf.make(labels, format)) } }.fold(
                { callback.onWriteFinished(arrayOf(PageRange.ALL_PAGES)) }, { callback.onWriteFailed(it.message) },
            )
    }
    context.getSystemService(PrintManager::class.java).print("QR labels", adapter, attributes)
}
