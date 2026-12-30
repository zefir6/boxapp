package app.boxapp.ui

import android.graphics.Bitmap
import android.util.LruCache
import android.view.Window
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Image
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.DialogWindowProvider
import androidx.core.view.WindowCompat
import app.boxapp.core.ImageTools
import app.boxapp.core.isCancelled
import app.boxapp.store.AppStore
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

val LocalStore = staticCompositionLocalOf<AppStore> { error("No store") }

/** Thumbnail of a photo stored on this phone. */
@Composable
fun LocalPhoto(name: String, size: Dp) {
    val store = LocalStore.current
    Photo("local/$name", size) { store.photos.load(name) }
}

/** Photo stored on the server. */
@Composable
fun RemotePhoto(itemID: String, photoID: String?, size: Dp) {
    val backend = LocalStore.current.settings.backend
    Photo(photoID?.let { "$itemID/$it" }, size) { backend?.photo(itemID, photoID!!) }
}

private val thumbnails = object : LruCache<String, Bitmap>(24 * 1024 * 1024) {
    override fun sizeOf(key: String, value: Bitmap) = value.byteCount
}

@Composable
private fun Photo(key: String?, size: Dp, load: suspend () -> ByteArray?) {
    val pixels = with(LocalDensity.current) { size.roundToPx() }
    val id = "$key@$pixels"
    val bitmap by produceState(thumbnails[id], id) {
        value = thumbnails[id]
        if (value != null || key == null) return@produceState
        try {
            value = load()?.let { withContext(Dispatchers.Default) { ImageTools.bitmap(it, pixels * 3 / 2) } }?.also { thumbnails.put(id, it) }
        } catch (error: Exception) { if (error.isCancelled) throw error }
    }
    Box(
        Modifier.size(size).clip(RoundedCornerShape(minOf(12.dp, size / 6))).background(MaterialTheme.colorScheme.surfaceVariant),
        contentAlignment = Alignment.Center,
    ) {
        val image = bitmap
        if (image != null) Image(image.asImageBitmap(), null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
        else Icon(Icons.Rounded.Image, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

/** Keeps the clock and battery readable; restores the previous look afterwards. */
@Composable
fun StatusBarIcons(window: Window, dark: Boolean) = DisposableEffect(window, dark) {
    val bars = WindowCompat.getInsetsController(window, window.decorView)
    val before = bars.isAppearanceLightStatusBars
    bars.isAppearanceLightStatusBars = dark
    onDispose { bars.isAppearanceLightStatusBars = before }
}

/** A screen on top of the current one, closed with its X or the back gesture. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun FullScreen(title: String, onClose: () -> Unit, actions: @Composable RowScope.() -> Unit = {}, content: @Composable (PaddingValues) -> Unit) {
    Dialog(onClose, DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        (LocalView.current.parent as? DialogWindowProvider)?.let { StatusBarIcons(it.window, dark = !isSystemInDarkTheme()) }
        Scaffold(
            Modifier.fillMaxSize().imePadding(),
            topBar = {
                TopAppBar(
                    title = { Text(title, maxLines = 1, overflow = TextOverflow.Ellipsis) }, actions = actions,
                    navigationIcon = { IconButton(onClose) { Icon(Icons.Rounded.Close, "Close") } },
                )
            },
            content = content,
        )
    }
}

@Composable
fun Message(icon: ImageVector, title: String, text: String, modifier: Modifier = Modifier, action: @Composable () -> Unit = {}) {
    Column(
        modifier.fillMaxWidth().padding(32.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp), horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Icon(icon, null, Modifier.size(48.dp))
        Text(title, style = MaterialTheme.typography.titleLarge)
        Text(text, textAlign = TextAlign.Center)
        action()
    }
}

@Composable
fun SectionTitle(text: String) = Text(
    text, Modifier.padding(start = 16.dp, end = 16.dp, top = 20.dp, bottom = 4.dp),
    color = MaterialTheme.colorScheme.primary, style = MaterialTheme.typography.titleSmall,
)

/** Needs attention, but nothing is lost. */
val warning: Color @Composable get() = MaterialTheme.colorScheme.tertiary

@Composable
fun ListRow(
    title: @Composable () -> Unit,
    modifier: Modifier = Modifier,
    overlineContent: @Composable (() -> Unit)? = null,
    supportingContent: @Composable (() -> Unit)? = null,
    leadingContent: @Composable (() -> Unit)? = null,
    trailingContent: @Composable (() -> Unit)? = null,
) = ListItem(
    modifier, overlineContent = overlineContent, supportingContent = supportingContent, leadingContent = leadingContent,
    trailingContent = trailingContent, content = title,
)
