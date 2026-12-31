package app.boxapp.ui

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.Settings
import androidx.activity.compose.LocalActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.core.ImageCapture
import androidx.camera.core.ImageCaptureException
import androidx.camera.core.TorchState
import androidx.camera.view.CameraController
import androidx.camera.view.LifecycleCameraController
import androidx.camera.view.PreviewView
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Cancel
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.ExpandMore
import androidx.compose.material.icons.rounded.FlashOff
import androidx.compose.material.icons.rounded.FlashOn
import androidx.compose.material.icons.rounded.Inventory2
import androidx.compose.material.icons.rounded.NoPhotography
import androidx.compose.material.icons.rounded.PhotoLibrary
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Text
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.LocalLifecycleOwner
import app.boxapp.core.AppError
import app.boxapp.core.isCancelled
import app.boxapp.core.text
import java.io.File
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.asExecutor
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext

/** Readable on top of any camera picture. */
private val veil = Color.Black.copy(alpha = 0.55f)

/** The home screen: pick a container once, then keep shooting. Everything else happens in the background. */
@Composable
fun CaptureScreen(openInbox: () -> Unit) {
    val store = LocalStore.current
    val context = LocalContext.current
    val haptics = LocalHapticFeedback.current
    val scope = rememberCoroutineScope()
    val camera = remember { LifecycleCameraController(context).apply { setEnabledUseCases(CameraController.IMAGE_CAPTURE) } }
    var pickingPlace by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var editing by remember { mutableStateOf<String?>(null) }
    var severalItems by rememberFlag("captureMultiple")
    val hasAI = store.settings.recognizer != null
    val multiple = severalItems && hasAI // only the AI can split a photo into several items

    fun work(block: suspend () -> Unit) {
        scope.launch {
            busy = true
            error = null
            try { block() } catch (failure: Exception) { if (failure.isCancelled) throw failure else error = failure.text } finally { busy = false }
        }
    }

    val library = rememberLauncherForActivityResult(ActivityResultContracts.PickMultipleVisualMedia(10)) { uris ->
        if (uris.isNotEmpty()) work {
            for (uri in uris) {
                val data = withContext(Dispatchers.IO) { runCatching { context.contentResolver.openInputStream(uri)?.use { it.readBytes() } }.getOrNull() }
                store.addCaptured(data ?: throw AppError("Could not load a photo"), multiple)
            }
        }
    }

    LocalActivity.current?.window?.let { StatusBarIcons(it, dark = false) }
    MaterialTheme(darkColorScheme()) {
        CompositionLocalProvider(LocalContentColor provides Color.White) {
            Box(Modifier.fillMaxSize().background(Color.Black)) {
                Viewfinder(camera)
                Column(Modifier.fillMaxSize().statusBarsPadding().padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Row(
                            Modifier.weight(1f, fill = false).clip(CircleShape).background(veil).clickable { pickingPlace = true }.testTag("placeButton")
                                .heightIn(min = 48.dp).padding(horizontal = 16.dp),
                            horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Icon(Icons.Rounded.Inventory2, null)
                            Text(
                                if (store.currentPlace == null) "Choose container" else store.path(store.state.currentPlaceID),
                                Modifier.weight(1f, fill = false), fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.StartEllipsis,
                            )
                            Icon(Icons.Rounded.ExpandMore, null)
                        }
                        Spacer(Modifier.weight(0.01f))
                        TorchButton(camera)
                    }
                    Spacer(Modifier.weight(1f))
                    error?.let {
                        Text(it, Modifier.clip(CircleShape).background(MaterialTheme.colorScheme.errorContainer).padding(horizontal = 16.dp, vertical = 8.dp))
                    }
                    LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        items(store.state.captured, key = { it }) { name ->
                            Box {
                                LocalPhoto(name, 72.dp)
                                Box(Modifier.align(Alignment.TopEnd).size(44.dp).clickable(role = Role.Button) { store.removeCaptured(name) }, Alignment.TopEnd) {
                                    Icon(Icons.Rounded.Cancel, "Remove photo", Modifier.padding(2.dp).background(Color.Black, CircleShape))
                                }
                            }
                        }
                    }
                    if (hasAI) SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
                        listOf("One item", "Several items").forEachIndexed { index, title ->
                            SegmentedButton(
                                selected = multiple == (index == 1), onClick = { severalItems = index == 1 },
                                shape = SegmentedButtonDefaults.itemShape(index, 2),
                                colors = SegmentedButtonDefaults.colors(inactiveContainerColor = veil),
                            ) { Text(title) }
                        }
                    }
                    Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween, Alignment.CenterVertically) {
                        SideButton(veil, { library.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) }) {
                            Icon(Icons.Rounded.PhotoLibrary, "Add from library")
                        }
                        Box(
                            Modifier.size(80.dp).alpha(if (busy) 0.5f else 1f).border(3.dp, Color.White, CircleShape).padding(7.dp)
                                .clip(CircleShape).background(Color.White)
                                .clickable(enabled = !busy, role = Role.Button) {
                                    work {
                                        store.addCaptured(camera.takePhoto(File(context.cacheDir, "capture.jpg")), multiple)
                                        haptics.performHapticFeedback(HapticFeedbackType.Confirm)
                                    }
                                }
                                .testTag("shutter").semantics { contentDescription = "Take photo" },
                        )
                        if (store.state.captured.isEmpty()) SideButton(veil, openInbox) {
                            Text("${store.state.drafts.size}", style = MaterialTheme.typography.titleMedium)
                            Text("Inbox", style = MaterialTheme.typography.labelMedium)
                        } else SideButton(Color(0xFF2E7D32), enabled = !busy, modifier = Modifier.testTag("finishItem"), onClick = {
                            val id = store.finishCapture(multiple)
                            if (!hasAI) editing = id // nobody else will fill it in
                            haptics.performHapticFeedback(HapticFeedbackType.Confirm)
                        }) {
                            Icon(Icons.Rounded.Check, null)
                            Text("Done", style = MaterialTheme.typography.labelMedium)
                        }
                    }
                }
            }
        }
    }
    editing?.let { id -> DraftEditor(id) { editing = null } }
    if (pickingPlace) PlacePicker(store.state.currentPlaceID, { pickingPlace = false }) { store.selectPlace(it) }
}

@Composable
private fun SideButton(color: Color, onClick: () -> Unit, modifier: Modifier = Modifier, enabled: Boolean = true, content: @Composable () -> Unit) {
    Column(
        modifier.size(72.dp, 60.dp).clip(RoundedCornerShape(16.dp)).background(color).clickable(enabled, role = Role.Button, onClick = onClick),
        Arrangement.Center, Alignment.CenterHorizontally,
    ) { content() }
}

@Composable
private fun TorchButton(camera: LifecycleCameraController) {
    val context = LocalContext.current
    val owner = LocalLifecycleOwner.current
    var available by remember { mutableStateOf(false) }
    var on by remember { mutableStateOf(false) }
    DisposableEffect(camera) {
        camera.initializationFuture.addListener({ available = camera.cameraInfo?.hasFlashUnit() == true }, ContextCompat.getMainExecutor(context))
        camera.torchState.observe(owner) { on = it == TorchState.ON }
        onDispose { camera.torchState.removeObservers(owner) }
    }
    if (available) IconButton({ camera.enableTorch(!on) }, Modifier.size(48.dp).clip(CircleShape).background(veil)) {
        Icon(if (on) Icons.Rounded.FlashOn else Icons.Rounded.FlashOff, if (on) "Turn light off" else "Turn light on")
    }
}

@Composable
private fun Viewfinder(camera: LifecycleCameraController) {
    val context = LocalContext.current
    val owner = LocalLifecycleOwner.current
    fun granted() = ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED
    var allowed by remember { mutableStateOf(granted()) }
    var asked by remember { mutableStateOf(false) }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { allowed = it; asked = true }
    LaunchedEffect(Unit) { if (!allowed) permission.launch(Manifest.permission.CAMERA) }
    LifecycleResumeEffect(Unit) { allowed = granted(); onPauseOrDispose {} } // it may have been changed in the system settings

    if (!context.packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY)) {
        Message(Icons.Rounded.NoPhotography, "No camera", "Add photos from your library.", Modifier.padding(top = 160.dp))
    } else if (allowed) {
        DisposableEffect(camera) {
            camera.bindToLifecycle(owner)
            onDispose { camera.unbind() }
        }
        AndroidView({ PreviewView(it).apply { controller = camera } }, Modifier.fillMaxSize())
    } else if (asked) {
        Message(Icons.Rounded.NoPhotography, "Camera access is off", "Allow it in Settings, or add photos from your library.", Modifier.padding(top = 160.dp)) {
            Button({ context.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", context.packageName, null))) }) {
                Text("Open Settings")
            }
        }
    }
}

/** Goes through a file, because there the picture carries its orientation. */
private suspend fun CameraController.takePhoto(file: File): ByteArray {
    suspendCancellableCoroutine { continuation ->
        val finished = object : ImageCapture.OnImageSavedCallback {
            override fun onImageSaved(results: ImageCapture.OutputFileResults) = continuation.resume(Unit)
            override fun onError(exception: ImageCaptureException) = continuation.resumeWithException(AppError("The camera did not take the photo. Try again."))
        }
        // Throws while the camera is still starting or not allowed.
        runCatching { takePicture(ImageCapture.OutputFileOptions.Builder(file).build(), Dispatchers.Main.asExecutor(), finished) }
            .onFailure { continuation.resumeWithException(AppError("The camera is not ready")) }
    }
    return withContext(Dispatchers.IO) { file.readBytes().also { file.delete() } }
}
