package app.boxapp.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.List
import androidx.compose.material.icons.rounded.Inbox
import androidx.compose.material.icons.rounded.Inventory2
import androidx.compose.material.icons.rounded.PhotoCamera
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Badge
import androidx.compose.material3.BadgedBox
import androidx.compose.material3.Icon
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import app.boxapp.store.Tab

private val Tab.icon get() = when (this) {
    Tab.Capture -> Icons.Rounded.PhotoCamera
    Tab.Inbox -> Icons.Rounded.Inbox
    Tab.Items -> Icons.AutoMirrored.Rounded.List
    Tab.Browse -> Icons.Rounded.Inventory2
    Tab.Settings -> Icons.Rounded.Settings
}

@Composable
fun Root(link: String? = null, onLinkOpened: () -> Unit = {}) {
    val store = LocalStore.current
    if (!store.settings.isConnected) return SettingsScreen()

    var tab by rememberSaveable { mutableStateOf(store.settings.startTab) }
    // Kept here so that switching tabs does not lose the place in a list.
    val items = remember { ItemsState() }
    val browse = remember { BrowseState() }
    LaunchedEffect(link) {
        if (link == null) return@LaunchedEffect
        store.placeForLink(link)?.let { browse.open(it.id); tab = Tab.Browse }
        onLinkOpened()
    }
    // Not while the key is still being typed in Settings.
    if (store.settings.needsAIConsent && tab != Tab.Settings) AlertDialog(
        {}, title = { Text("Send photos to ${store.settings.aiProvider.company}?") }, text = { Text(store.settings.aiProvider.consentText) },
        confirmButton = { TextButton({ store.settings.allowAI(); store.resume() }) { Text("Allow") } },
        dismissButton = { TextButton({ store.settings.useAI = false }) { Text("Don't use AI") } },
    )
    BackHandler(tab != store.settings.startTab) { tab = store.settings.startTab }
    Scaffold(
        contentWindowInsets = WindowInsets(0),
        bottomBar = {
            NavigationBar {
                for (entry in Tab.entries) NavigationBarItem(
                    selected = tab == entry, onClick = { tab = entry }, label = { Text(entry.name) }, modifier = Modifier.testTag("tab${entry.name}"),
                    icon = {
                        val count = if (entry == Tab.Inbox) store.state.drafts.size else 0
                        BadgedBox({ if (count > 0) Badge { Text("$count") } }) { Icon(entry.icon, null) }
                    },
                )
            }
        },
    ) { padding ->
        Box(Modifier.fillMaxSize().padding(padding).consumeWindowInsets(padding)) {
            when (tab) {
                Tab.Capture -> CaptureScreen { tab = Tab.Inbox }
                Tab.Inbox -> InboxScreen()
                Tab.Items -> ItemsScreen(items)
                Tab.Browse -> BrowseScreen(browse) { tab = Tab.Capture }
                Tab.Settings -> SettingsScreen()
            }
        }
    }
}
